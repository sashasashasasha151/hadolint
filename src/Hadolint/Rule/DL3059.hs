module Hadolint.Rule.DL3059 (rule) where

import Hadolint.Rule
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax


-- | The previous instruction, if it was a `RUN`: its flags and the number of
-- commands in it. 'Nothing' means the previous instruction was not a `RUN`.
-- Using 'Maybe' instead of an extra constructor means the fields can only be
-- read once a `RUN` has been seen.
data PrevRun = PrevRun {flags :: RunFlags, count :: Int}
  deriving (Eq)

-- | This Rule catches multiple consecutive `RUN` instructions.
-- It ignores the case where multiple commands are chained together (e.g. with
-- `&&`) because in that case the programmer most likely has deliberately
-- chosen to use multiple `RUN` instructions. Cases where --mount=xxx flags
-- differ are excluded as well.
rule :: Rule Shell.ParsedShell
rule = customRule check (emptyState Nothing)
  where
    code = "DL3059"
    severity = DLInfoC
    message = "Multiple consecutive `RUN` instructions. Consider consolidation."

    check line st (Run (RunArgs ar fl)) =
      case state st of
        Just (PrevRun prevFlags prevCount)
          | prevFlags == fl && commands <= 2 && prevCount <= 2 ->
              st |> addFail CheckFailure {..}
        _ -> st |> replaceWith (Just PrevRun {flags = fl, count = commands})
      where
        commands = foldArguments countCommands ar
    check _ st (Comment _) = st
    check _ st _ = st |> replaceWith Nothing
{-# INLINEABLE rule #-}

countCommands :: Shell.ParsedShell -> Int
countCommands script = length $ Shell.presentCommands script
