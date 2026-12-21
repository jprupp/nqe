{-# LANGUAGE LambdaCase #-}

import Backoff (waitForever)
import Control.Concurrent.Async
  ( AsyncCancelled (..),
    ExceptionInLinkedThread (..),
    cancel,
  )
import Control.Concurrent.MVar (newEmptyMVar, putMVar, takeMVar)
import Control.Concurrent.STM (atomically, check)
import Control.Exception
import Control.Monad
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import NQE
import System.Timeout (timeout)
import Test.Hspec

data Pong = Pong deriving (Eq, Show)

newtype Ping = Ping (Listen Pong)

data TestError
  = TestError1
  | TestError2
  deriving (Show, Eq)

instance Exception TestError

-- | Work that never blocks: it can be interrupted only by a thread that has
-- asynchronous exceptions unmasked.
busy :: IORef Int -> IO ()
busy counter = forever $ atomicModifyIORef' counter (\n -> (n + 1, ()))

testError :: Selector TestError
testError = const True

testError1 :: Selector TestError
testError1 e = e == TestError1

threadError :: (Exception e) => Selector e -> Selector ExceptionInLinkedThread
threadError e (ExceptionInLinkedThread _ s) = maybe False e (fromException s)

notifError :: (Exception e) => Selector e -> Selector (Maybe SomeException)
notifError e s = maybe False e (s >>= fromException)

-- A child that died of an asynchronous exception, as its supervisor reports it.
asyncChildError :: (Exception e) => Selector e -> Selector AsyncChildException
asyncChildError e (AsyncChildException s) = maybe False e (fromException s)

-- | The result of the action, or nothing after a minute: a backstop, so
-- that a test whose event never comes fails instead of hanging.
backstop :: IO a -> IO (Maybe a)
backstop = timeout (60 * 1000 * 1000)

pongServer :: Inbox Ping -> IO ()
pongServer mbox =
  forever $ do
    Ping r <- receive mbox
    atomically (r Pong)

main :: IO ()
main =
  hspec $ do
    describe "two communicating processes" $
      it "exchange ping/pong messages" $ do
        g <- withProcess pongServer (query Ping)
        g `shouldBe` Pong
    describe "timeouts" $ do
      it "give up on a query that is never answered" $ do
        inbox <- newInbox :: IO (Inbox Ping)
        queryU (10 * 1000) Ping inbox `shouldReturn` Nothing
      it "give up on a message that never comes" $ do
        inbox <- newInbox :: IO (Inbox Pong)
        receiveMatchU (10 * 1000) inbox Just `shouldReturn` Nothing
      it "do not get in the way of an answer" $ do
        -- a minute: a backstop, which the answer comes well before
        g <- withProcess pongServer (queryS 60 Ping)
        g `shouldBe` Just Pong
    describe "supervisor" $ do
      it "all processes end without failure" $ do
        let action =
              withSupervisor KillAll $ \sup -> do
                first <- newEmptyMVar
                second <- newEmptyMVar
                _ <- addChild sup (putMVar first () >> waitForever)
                _ <- addChild sup (putMVar second () >> waitForever)
                -- both children run when the supervisor stops them
                takeMVar first >> takeMVar second
        action `shouldReturn` ()
      it "one process crashes" $ do
        let action =
              withSupervisor IgnoreGraceful $ \sup -> do
                _ <- addChild sup waitForever
                _ <- addChild sup (throwIO TestError1)
                -- the crash ends this wait
                waitForever
        backstop action `shouldThrow` threadError testError1
      it "reports a child that was cancelled behind its back" $ do
        let cancelled AsyncCancelled = True
            action =
              withSupervisor KillAll $ \sup -> do
                child <- addChild sup waitForever
                cancel child
                -- the report of the child ends this wait
                waitForever
        backstop action `shouldThrow` threadError (asyncChildError cancelled)
      it "stops a child that never blocks" $ do
        counter <- newIORef (0 :: Int)
        started <- newEmptyMVar
        done <- backstop . withSupervisor IgnoreAll $ \sup -> do
          child <- addChild sup (atomicModifyIORef' counter (\n -> (n + 1, ())) >> putMVar started () >> busy counter)
          takeMVar started
          removeChild sup child
        done `shouldBe` Just ()
        readIORef counter >>= (`shouldSatisfy` (> 0))
      -- The time limit of the child is the asynchronous exception that
      -- stops it. The work never ends, so the limit is the only way it can
      -- end, on a computer of any speed.
      it "lets a child time out of work that never blocks" $ do
        counter <- newIORef (0 :: Int)
        result <- newEmptyMVar
        got <- withSupervisor IgnoreAll $ \sup -> do
          _ <- addChild sup (timeout (100 * 1000) (busy counter) >>= putMVar result)
          backstop (takeMVar result)
        got `shouldBe` Just Nothing
      it "monitors processes" $ do
        let rcv i = receive i :: IO (Maybe SomeException)
        (inbox, mailbox) <- newMailbox
        (t1, t2) <-
          withSupervisor (Notify ((`sendSTM` mailbox) . snd)) $ \sup -> do
            _ <- addChild sup (throwIO TestError1)
            _ <- addChild sup (throwIO TestError2)
            (,) <$> rcv inbox <*> rcv inbox
        t1 `shouldSatisfy` notifError testError
        t2 `shouldSatisfy` notifError testError
    describe "pubsub" $ do
      it "sends messages to all subscribers" $ do
        let msgs = words "hello world"
        (inbox1, mbox1) <- newMailbox
        (inbox2, mbox2) <- newMailbox
        (msgs1, msgs2) <-
          withPublisher $ \pub -> do
            _ <- subscribe pub (`sendSTM` mbox1)
            _ <- subscribe pub (`sendSTM` mbox2)
            mapM_ ((`send` pub) . Event) msgs
            msgs1 <- replicateM 2 (receive inbox1)
            msgs2 <- replicateM 2 (receive inbox2)
            return (msgs1, msgs2)
        msgs1 `shouldBe` msgs
        msgs2 `shouldBe` msgs
      it "subscribes for the length of a scope" $ do
        (msg, closed) <-
          withPublisher $ \pub -> do
            (inbox, msg) <-
              withSubscription pub $ \inbox -> do
                publish "hello" pub
                (,) inbox <$> receive inbox
            publish "world" pub
            -- The publisher handles messages in order, so by the
            -- time it answers this it has dealt with "world".
            _ <- subscribe pub (const (return ()))
            (,) msg <$> mailboxEmpty inbox
        msg `shouldBe` "hello"
        closed `shouldBe` True
      it "drops messages when bounded queue full" $ do
        let msgs = words "hello world drop"
        let f mbox msg =
              mailboxFullSTM mbox >>= \case
                True -> return ()
                False -> msg `sendSTM` mbox
        msgs' <-
          withPublisher $ \pub -> do
            inbox <- newBoundedInbox 2
            _ <- subscribe pub (f (inboxToMailbox inbox))
            mapM_ ((`send` pub) . Event) msgs
            atomically $ check =<< mailboxFullSTM inbox
            -- The publisher handles messages in order, so by the time it
            -- answers this it has dropped "drop".
            _ <- subscribe pub (const (return ()))
            msgs' <- replicateM 2 (receive inbox)
            Event "meh" `send` pub
            msg <- receive inbox
            return $ msgs' <> [msg]
        msgs' `shouldBe` words "hello world meh"
