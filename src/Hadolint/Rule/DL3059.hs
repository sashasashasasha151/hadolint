module Hadolint.Rule.DL3059 (rule) where

import Hadolint.Rule
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax


-- | The flags and the number of commands of the `RUN` instruction directly
-- before the current instruction.
data PreviousRun = PreviousRun RunFlags Int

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

    -- The state is the previous instruction if it was a `RUN`, and Nothing
    -- otherwise. What is known about the previous `RUN` can only be reached
    -- by matching on it, so it cannot be read when there was none.
    check line st (Run (RunArgs ar fl)) =
      case state st of
        Just (PreviousRun flags count)
          | flags == fl && commands <= 2 && count <= 2 ->
              st |> addFail CheckFailure {..}
        _ -> st |> replaceWith (Just (PreviousRun fl commands))
      where
        commands = foldArguments countCommands ar
    check _ st (Comment _) = st
    check _ st _ = st |> replaceWith Nothing
{-# INLINEABLE rule #-}

countCommands :: Shell.ParsedShell -> Int
countCommands script = length $ Shell.presentCommands script
