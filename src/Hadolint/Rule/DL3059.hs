module Hadolint.Rule.DL3059 (rule) where

import Hadolint.Rule
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax


-- | What is remembered about the `RUN` instruction directly before the
-- current one. The rule state is a @Maybe PreviousRun@: 'Nothing' when the
-- previous instruction was not a `RUN`.
data PreviousRun = PreviousRun { flags :: RunFlags, count :: Int }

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
        Just previous
          | flags previous == fl,
            not (foldArguments countCommands ar > 2 || count previous > 2) ->
              st |> addFail CheckFailure {..}
        _ -> st |> modify (remember fl (foldArguments countCommands ar))
    check _ st (Comment _) = st
    check _ st _ = st |> modify reset
{-# INLINEABLE rule #-}

remember :: RunFlags -> Int -> Maybe PreviousRun -> Maybe PreviousRun
remember fl cn _ = Just PreviousRun { flags = fl, count = cn }

reset :: Maybe PreviousRun -> Maybe PreviousRun
reset _ = Nothing

countCommands :: Shell.ParsedShell -> Int
countCommands script = length $ Shell.presentCommands script
