module Hadolint.Rule.DL3059 (rule) where

import Hadolint.Rule
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax


-- | The flags and the number of commands of the `RUN` instruction directly
-- before the current one, if the previous instruction was a `RUN`.
data PreviousRun = PreviousRun { flags :: RunFlags, count :: Int }

type Acc = Maybe PreviousRun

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

    check line st (Run (RunArgs ar fl))
      | Just previous <- state st,
        flags previous == fl,
        not (foldArguments countCommands ar > 2 || count previous > 2) =
          st |> addFail CheckFailure {..}
      | otherwise =
          st |> modify (remember fl (foldArguments countCommands ar))
    check _ st (Comment _) = st
    check _ st _ = st |> modify reset
{-# INLINEABLE rule #-}

remember :: RunFlags -> Int -> Acc -> Acc
remember fl cn _ = Just PreviousRun { flags = fl, count = cn }

reset :: Acc -> Acc
reset _ = Nothing

countCommands :: Shell.ParsedShell -> Int
countCommands script = length $ Shell.presentCommands script
