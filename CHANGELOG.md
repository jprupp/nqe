# Changelog
All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](http://keepachangelog.com/en/1.0.0/)
and this project adheres to the
[Haskell Package Versioning Policy](https://pvp.haskell.org/).

## Unreleased

### Added

- `flake.nix`, for the tests and the documentation with Nix: the package,
  whose build runs the tests, and a development shell (`nix develop`), in
  which `haskell-dev --nix` runs Cabal without Hackage.
  The test suite is now named `spec`, the name `haskell-dev test` runs.

### Changed
- The package builds with `-Wall`; the tests no longer import `conduit`, which
  is a dependency of the library only.
- The boilerplate `Setup.hs` is gone (the build type is Simple), and `.gitignore`
  lists only what this build produces.
- `conduitMailbox` no longer needs `Typeable msg`, which nothing used.
- The package's homepage, bug tracker and source repository are those of
  jprupp/nqe, where the repository lives now.
- The library no longer depends on `containers`, which it did not use, nor
  the tests on `bytestring`, `conduit-extra`, `exceptions`, `stm-conduit` and
  `text`; CI and `stack.yaml` no longer install zlib, which only
  `conduit-extra` needed.
- The Haddock and the README describe the current design only; the README no
  longer names haskoin-node, which is retired.
- CI runs through the workflow that the Haskell packages of jprupp share in
  [jprupp/tools](https://github.com/jprupp/tools), with the check of
  `stack.yaml` for local paths (`check-stack-paths`).
- The test of two children that crash under `IgnoreGraceful` goes: the
  test of one child that crashes runs the same re-throw, and the test of
  monitoring has two children that crash.

## 0.7.0 - 2026-11-15
### Changed
- Every function runs in plain `IO` (or `STM`, as before) instead of any
  `MonadIO` or `MonadUnliftIO` monad. This breaks backwards compatibility.
  Names and argument orders are the same.
- `conduitMailbox` is a `ConduitT msg o IO ()`.
- A supervisor with the `KillAll` or `IgnoreGraceful` strategy re-throws an
  asynchronous exception that stopped a child wrapped in the new
  `AsyncChildException`. It used to be wrapped in `SyncExceptionWrapper` from
  `unliftio`. Other exceptions are re-thrown unchanged, as before.
- The publisher loop uses `forever`. The workaround of 0.6.7 was only needed
  for `LoggingT`.

### Fixed
- A child of a supervisor that never blocks can be stopped. Children ran
  with asynchronous exceptions masked, because the supervisor forks them
  inside the mask under which it registers them, and a forked thread
  inherits the mask. Such a child could be interrupted only where it
  blocked: one that computed in a loop could not be cancelled, a `timeout`
  inside it never fired, and `removeChild` and the end of its supervisor
  waited for it for good. Children now start unmasked.

### Added
- `AsyncChildException`.
- Tests for timeouts, for `withSubscription`, for a supervised child that
  is cancelled directly, and for children that never block.

### Removed
- The dependencies on `unliftio` and `mtl`. The library now depends on `async`
  directly.

### Migrating
- Code that already runs in `IO` needs no change to its calls. If it imported
  `UnliftIO` only to use NQE, it can take `atomically` from
  `Control.Concurrent.STM`, `threadDelay` from `Control.Concurrent`, `cancel`
  and `Async` from `Control.Concurrent.Async`, and exceptions from
  `Control.Exception`.
- Code in another monad has to lift: `liftIO (send msg mbox)`. For the
  functions that take an action (`withProcess`, `process`, `withSupervisor`,
  `withPublisher`, `withSubscription`), run your monad inside the `IO` action.
  With a `ReaderT env IO` stack, for example:

  ```haskell
  env <- ask
  liftIO $ withProcess (\inbox -> runReaderT (server inbox) env) $ \p ->
    runReaderT (client p) env
  ```

- In a conduit over another monad, write `transPipe liftIO (conduitMailbox m)`.
- If you match on `SyncExceptionWrapper` in an exception re-thrown by a
  supervisor, match on `AsyncChildException` instead.
- The behaviour with exceptions is otherwise the same as in 0.6.9: supervisors
  stop their children, and `withSubscription` unsubscribes, with asynchronous
  exceptions blocked uninterruptibly.

## 0.6.9
### Added
- More and better documentation than in version 0.6.8.

## 0.6.8
### Added
- Update documentation everywhere.

## 0.6.7
### Changed
- Use `>>=` explicitly to avoid problems with the LoggingT monad.

## 0.6.6
### Changed
- Simplify author name.
- Bump LTS Haskell.

## 0.6.5
### Fixed
- Don't call `waitAnyCatchSTM` with an empty list.

## 0.6.4
### Fixed
- Import `Control.Monad` to fix `mtl-2.3` issue.

## 0.6.3
### Changed
- Add `publish` and `publishSTM` functions.

## 0.6.2
### Changed
- Change license to MIT.

## 0.6.1
### Changed
- Make it compatible with `newTBQueue` getting `Natural` instead of `Int`.

## 0.6.0
### Changed
- Overhaul entire API in a non-backwards-compatible way.
- Separate read/write from write-only mailbox types.
- Improve documentation.

## 0.5.0
### Added
- `Inbox` type is now comparable for equality.
- Haddock documentation for all functions, types and classes.
- Expose `SupervisorMessage` type alias.
- Expose `Publisher` type alias.

### Changed
- Change `Mailbox` typeclass.
- Simplify PubSub module.
- Replace network features with a single conduit.
- Multiple API changes.

### Removed
- Remove dispatcher functions.

## 0.4.1
### Changed
- Specify different dependencies for test and library.

### Removed
- Remove Cabal file from repository.

## 0.4.0
### Added
- Changelog and semantic versions.
- Raw TCP actors.
- Move to `package.yaml` and `hpack`.
- Type-safe asynchronous messages.
- Supervisors for `MonadUnliftIO` actions.
- Test suite.
- PubSub actor.
- Support for bounded PubSub subscribers.
