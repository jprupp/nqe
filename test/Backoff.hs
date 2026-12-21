-- | The one module of the tests that may hold a delay. The tests decide by
-- events; a check of the test code refuses a delay anywhere else.
module Backoff (waitForever) where

import Control.Concurrent (threadDelay)
import Control.Monad (forever)

-- | Wait until an asynchronous exception comes. The delay is no time that a
-- test waits for: the wait ends only by an exception (maxBound microseconds
-- are thousands of centuries).
waitForever :: IO a
waitForever = forever (threadDelay maxBound)
