module Hadolint.Rule.DL3059 (rule) where

import Hadolint.Rule
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax


-- | The previous instruction, if it was a @RUN@ (comments are skipped).
-- Keeping the "no previous RUN" case outside the record means its fields are
-- total, and the guards below cannot read them without a previous @RUN@.
data PreviousRun = PreviousRun {flags :: RunFlags, count :: Int}

-- | This Rule catches multiple consecutive `RUN` instructions.
-- It ignores the case where multiple commands are chained together (e.g. with
-- `&&`) because in that case the programmer most likely has deliberately
-- chosen to use multiple `RUN` instructions. Cases where --mount=xxx flags
-- differ are excluded as well.
rule :: Rule Shell.ParsedShell
rule = customRule check Nothing
  where
    code = "DL3059"
    severity = DLInfoC
    message = "Multiple consecutive `RUN` instructions. Consider consolidation."

    check line st (Run (RunArgs ar fl))
      | Just previous <- state st,
        flags previous == fl,
        commands <= 2 && count previous <= 2 =
          st |> addFail CheckFailure {..}
      | otherwise = st |> replaceWith (Just (PreviousRun fl commands))
      where
        commands = foldArguments countCommands ar
    check _ st (Comment _) = st
    check _ st _ = st |> replaceWith Nothing
{-# INLINEABLE rule #-}

countCommands :: Shell.ParsedShell -> Int
countCommands script = length $ Shell.presentCommands script
