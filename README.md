# NQE: Not Quite Erlang

[![Hackage](https://img.shields.io/hackage/v/nqe.svg)](https://hackage.haskell.org/package/nqe)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/jprupp/nqe/blob/master/LICENSE)

NQE is a small Haskell library for concurrency in the style of Erlang/OTP. It
gives you:

- **processes**: threads that own their state and receive messages in an inbox;
- **supervisors**: threads that start child threads and decide what happens
  when one stops;
- **publishers**: threads that broadcast each message to any number of
  subscribers.

It is built on [stm](https://hackage.haskell.org/package/stm) and
[async](https://hackage.haskell.org/package/async), runs in plain `IO` and
`STM`, and has no C dependencies. It was written for
[haskoin-store](https://github.com/jprupp/haskoin-store), whose components
announce events to each other through NQE publishers.

Links: [API documentation](https://hackage.haskell.org/package/nqe),
[changelog](CHANGELOG.md), [bug reports](https://github.com/jprupp/nqe/issues).

## When to use it

Concurrency bugs mostly come from threads that share mutable state. Erlang's
answer is to give each piece of state one owner, a *process*. Other code cannot
touch the state: it sends the process a message and, if it needs an answer,
waits for a reply. The process handles one message at a time, so its state is
never seen half-changed.

Use NQE when your program is a set of long-lived components that talk to each
other: network services, nodes, pipelines, background workers. If you only need
to run a few things in parallel and collect the results, plain `async` is
simpler.

NQE is *not quite* Erlang: no distribution across machines, no process
registry (pass `Mailbox` values around instead) and no automatic restarts. A
supervisor reports or ignores dead children; your code decides whether to
start them again.

## Install

Add `nqe` and `stm` to your dependencies (`stm` provides `atomically`, which
you need to run a reply callback). With hpack, in `package.yaml`:

```yaml
dependencies:
  - nqe
  - stm
```

With Cabal, in the `build-depends` of your `.cabal` file. If your Stack
snapshot has no `nqe` or an older one, add `nqe-0.7.0` to `extra-deps` in
`stack.yaml`.

## Quick start

A server that answers `Ping` with `Pong`, and a client that asks it once:

```haskell
import Control.Concurrent.STM (atomically)
import Control.Monad (forever)
import NQE

data Pong = Pong deriving (Show)

newtype Ping = Ping (Listen Pong)

pongServer :: Inbox Ping -> IO ()
pongServer inbox = forever $ do
  Ping reply <- receive inbox
  atomically (reply Pong)

main :: IO ()
main = withProcess pongServer $ \p -> do
  pong <- query Ping p
  print pong -- Pong
```

`withProcess` runs `pongServer` in a new thread, passes its handle to the
function, and stops the thread when the function returns. If the server
throws, the exception is re-thrown in `main`.

## Concepts

| Type            | What it is                                                         |
| --------------- | ------------------------------------------------------------------ |
| `Inbox msg`     | The receiving end of a channel. Owned by one process.              |
| `Mailbox msg`   | The sending end of a channel. Share it with any thread.            |
| `Process msg`   | A running thread (`Async ()`) together with its `Mailbox`.         |
| `Listen a`      | An `a -> STM ()` callback, used for replies and subscriptions.     |
| `Supervisor`    | A process that starts, monitors and stops child threads.           |
| `Publisher msg` | A process that forwards every message it gets to its subscribers.  |

- **Replies are callbacks.** A request that needs an answer carries a `Listen`.
  The receiver runs it in `STM` to deliver the reply. `query` makes a `TMVar`,
  sends the request with a callback that fills it, and waits. The sender
  chooses where the reply goes (a queue, a counter, a log); the receiver does
  not care.
- **Channels are STM queues.** `TQueue` and `TBQueue` have both the sending and
  the receiving instance (`OutChan`, `InChan`), `Inbox` too, and `Mailbox` and
  `Process` only the sending one. So `send` works on all of them and `receive`
  on the first three. `wrapChannel` turns any channel with both instances into
  an `Inbox`. Mailboxes and inboxes carry a unique identifier: two are equal
  when they come from the same inbox, and mailboxes and processes can be
  `HashMap` keys.
- **Bounded inboxes give back-pressure.** Senders block while the inbox is
  full, so a fast producer cannot fill the memory.
- **Failures are loud.** `withProcess` and `process` link the new thread to the
  caller, so an exception in the process is re-thrown in the caller as an
  `ExceptionInLinkedThread`. The `with` functions tie a process, supervisor or
  subscription to a block of code, so it cannot outlive the block, even on an
  exception.

## Tutorial: a counter service

A process that keeps a count, other code that adds to it and reads it, and a
supervisor that stops the program if the counter crashes.

**1. Describe the messages.** A request that needs an answer carries a `Listen`:

```haskell
data CounterMsg
  = Increment Int -- fire and forget
  | GetCount (Listen Int) -- request with a reply
```

**2. Write the process.** It owns its state, passed along the loop, so there is
no shared variable:

```haskell
counter :: Inbox CounterMsg -> IO ()
counter inbox = go 0
  where
    go n =
      receive inbox >>= \case
        Increment k -> go (n + k)
        GetCount reply -> atomically (reply n) >> go n
```

**3. Give it an interface.** Callers should not know the messages. Wrap them in
functions that take the send-only `Mailbox`:

```haskell
increment :: Mailbox CounterMsg -> Int -> IO ()
increment mbox k = send (Increment k) mbox

getCount :: Mailbox CounterMsg -> IO Int
getCount = query GetCount
```

**4. Start it under a supervisor and use it:**

```haskell
{-# LANGUAGE LambdaCase #-}

import Control.Concurrent.STM (atomically)
import Control.Monad (replicateM_)
import NQE

main :: IO ()
main = do
  (inbox, mbox) <- newMailbox
  withSupervisor KillAll $ \sup -> do
    _ <- addChild sup (counter inbox)
    replicateM_ 1000 (increment mbox 1)
    getCount mbox >>= print -- 1000
```

The counter never ends on its own, so any stop is a failure. `KillAll` stops the
group when any child stops, and re-throws the child's exception in `main`.

**Where next.** Use `newBoundedInbox` if producers can outrun the counter. Use
`queryS 5 GetCount mbox` instead of `query` if the counter might be gone, so
callers do not hang. Publish each change with a `Publisher` so that other
components can react to it.

## Usage guide

### Send and receive

```haskell
send msg mailbox                     -- queue a message
msg <- receive inbox                 -- block for the next one
empty <- mailboxEmpty inbox
```

`receiveMatch` takes the first message that a function accepts and leaves the
others in the inbox in their original order:

```haskell
n <- receiveMatch inbox $ \case
  Result n -> Just n
  _ -> Nothing
```

`query` and `receiveMatch` have versions with a timeout in seconds (`queryS`,
`receiveMatchS`) or microseconds (`queryU`, `receiveMatchU`); they return
`Nothing` when the time runs out. `sendSTM`, `receiveSTM` and
`receiveMatchSTM` combine with other `STM` actions in one transaction.

### Bounded inboxes

```haskell
inbox <- newBoundedInbox 100
```

Senders block while the inbox holds 100 messages. To drop messages instead of
blocking, check `mailboxFullSTM`:

```haskell
atomically $ mailboxFullSTM mbox >>= \full -> unless full (sendSTM msg mbox)
```

### Supervisors

A supervisor runs child actions of type `IO ()` and reacts when one stops,
according to its `Strategy`:

| Strategy         | A child returns normally        | A child throws                            |
| ---------------- | ------------------------------- | ----------------------------------------- |
| `KillAll`        | stop everything                 | stop everything and re-throw              |
| `IgnoreGraceful` | ignore it                       | stop everything and re-throw              |
| `IgnoreAll`      | ignore it                       | ignore it                                 |
| `Notify listen`  | call `listen (child, Nothing)`  | call `listen (child, Just exception)`     |

Pick the strategy by asking what a dead child means for the group. Useless
without every child: `KillAll`. Children are jobs that may finish but must not
crash: `IgnoreGraceful`. Independent children, such as one per connection:
`IgnoreAll` or `Notify`.

```haskell
withSupervisor KillAll $ \sup -> do
  _ <- addChild sup worker1
  w2 <- addChild sup worker2
  removeChild sup w2 -- stop one child and wait for it
  mainLoop
```

When a supervisor stops, it cancels all its children and waits for them, with
asynchronous exceptions blocked, so no child is left behind. A child that
refuses to die holds up the supervisor.

`KillAll` and `IgnoreGraceful` re-throw the exception that stopped a child. If
the child died of an asynchronous exception (for example someone called
`cancel` on it instead of `removeChild`), the supervisor throws it wrapped in
`AsyncChildException`, so that it is not mistaken for a normal cancellation of
the supervisor. `Notify` always gets the original exception.

### Publishers

```haskell
withPublisher $ \pub ->
  withSubscription pub $ \inbox -> do
    publish "hello" pub
    receive inbox >>= putStrLn
```

`withSubscription` makes an unbounded inbox, subscribes it, and unsubscribes it
when the function returns. For a bounded or filtered subscription, call
`subscribe` with your own `Listen` action and `unsubscribe` later.

### Conduit

`conduitMailbox` is a sink that sends every value it receives to a mailbox. With
a bounded mailbox, a slow consumer slows down the producer:

```haskell
runConduit $ sourceHandle h .| linesUnboundedAsciiC .| conduitMailbox mbox
```

It runs in `IO`; in a pipeline over another monad, use `transPipe liftIO`.

### Modules

`NQE` re-exports all of these.

| Module                              | Contents                                              |
| ----------------------------------- | ----------------------------------------------------- |
| `Control.Concurrent.NQE.Process`    | Inboxes, mailboxes, processes, send, receive, query   |
| `Control.Concurrent.NQE.Supervisor` | Supervisors, strategies, adding and removing children |
| `Control.Concurrent.NQE.Publisher`  | Publishers and subscriptions                          |
| `Control.Concurrent.NQE.Conduit`    | `conduitMailbox`                                      |

## Pitfalls

- A `Listen` action runs inside the receiver's `STM` transaction. Keep it short
  and never let it retry, or the receiver blocks.
- `query` waits forever if the receiver never answers, and two processes that
  query each other deadlock. Use `queryS` or `queryU` when the other side might
  be gone, and keep requests flowing in one direction.
- `process`, `publisher` and `supervisor` start threads that you must cancel
  yourself. Prefer the `with` versions.
- A subscription made with `subscribe` lasts until `unsubscribe`. Forgetting it
  leaks the callback and everything it refers to.
- `withSubscription` uses an unbounded inbox: read from it, or it grows without
  limit.
- Everything runs in `IO`. From a `ReaderT` or `LoggingT` stack, call NQE with
  `liftIO`, and run the stack again inside the `IO` action you give to
  `withProcess`, `addChild` and the like.
- Do not catch `SomeException` around NQE calls without letting asynchronous
  exceptions through: `cancel` and thread linking work by throwing them.

## Develop

The `stack.yaml` and the Nix flake that build this package are in
[jprupp/haskoin](https://github.com/jprupp/haskoin), which has every package of the
project as a submodule, this one in `repos/nqe`. In a clone of it:

```sh
stack test nqe                                       # build and test with Stack
nix build '.?submodules=1#nqe'                       # the library
nix build '.?submodules=1#checks.x86_64-linux.nqe'   # the same, with its tests run in Nix's sandbox
nix develop '.?submodules=1#nqe'                     # a shell with GHC and the dependencies
```

[haskell-dev](https://github.com/jprupp/tools) is the everyday tool: in the folder of this package, `haskell-dev build`,
`haskell-dev test` and `haskell-dev docs` run Cabal in that shell, compiling only what changed; `--stack` runs one of
them with Stack instead.

Nix sees only files that git knows: `git add -N` a new file before building. The flake names the project's binary
cache, `https://packages.haskoin.com/nix`; Nix uses it for a user it trusts, or with `--accept-flake-config`.

`package.yaml` is the source of the package description; change it, not
`nqe.cabal`, which [hpack](https://github.com/sol/hpack) generates. The tests
are in `test/Spec.hs` ([hspec](https://hspec.github.io/)). Tools from
[jprupp/tools](https://github.com/jprupp/tools):

```sh
haskell-dev docs           # build the Haddock pages and check the comments
haskell-format             # format every Haskell file with ormolu
haskell-release --dry-run  # build, test and pack a release without publishing
```

Pull requests are welcome. Keep the style of the surrounding code, add tests
for the behaviour you change, and describe the change in `CHANGELOG.md` ([Keep a
Changelog](https://keepachangelog.com/en/1.0.0/), with [PVP](https://pvp.haskell.org/)
versions).

## License

MIT; see [LICENSE](LICENSE).
