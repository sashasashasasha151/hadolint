module Hadolint.Rule.DL3059 (rule) where

import Hadolint.Rule
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax


-- | Flags and command count of the previous instruction, if that was a
-- @RUN@. The rule's state is @Maybe Acc@: 'Nothing' when the previous
-- instruction was not a @RUN@ (comments are skipped).
data Acc = Acc { flags :: RunFlags, count :: Int }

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
        Nothing -> st |> modify (remember fl commands)
        Just previous
          | flags previous /= fl -> st |> modify (remember fl commands)
          | commands > 2 || count previous > 2 -> st |> modify (remember fl commands)
          | otherwise -> st |> addFail CheckFailure {..}
      where
        commands = foldArguments countCommands ar
    check _ st (Comment _) = st
    check _ st _ = st |> modify reset
{-# INLINEABLE rule #-}

remember :: RunFlags -> Int -> Maybe Acc -> Maybe Acc
remember fl cn _ = Just Acc { flags = fl, count = cn }

reset :: Maybe Acc -> Maybe Acc
reset _ = Nothing

countCommands :: Shell.ParsedShell -> Int
countCommands script = length $ Shell.presentCommands script
