module Hadolint.Rule.DL3066 (rule) where

import Data.Char qualified as Char
import Data.IntMap.Strict qualified as Map
import Data.Sequence qualified as Seq
import Data.Set qualified as Set
import Data.Text qualified as Text
import Hadolint.Rule
import Language.Docker.Syntax

data Acc = Acc
  { stageLine :: Linenumber,
    lines :: Map.IntMap Linenumber,
    args :: Set.Set Text.Text
  }
  deriving (Show)

-- | The state before anything has been seen. There is no separate "empty"
-- constructor: instructions above the first FROM belong to a stage "starting
-- at line 0", and every helper below has a single definition.
initialAcc :: Acc
initialAcc = Acc 0 Map.empty Set.empty

rule :: Rule args
rule = veryCustomRule check (emptyState initialAcc) mark
  where
    code = "DL3066"
    severity = DLInfoC
    message = "Non-numeric user-id may not be resolvable by host system"

    check line st (From _) = st |> modify forgetStage |> modify (rememberStage line)
    check line st (User u)
      | Text.all Char.isDigit $ getUid u = st |> modify forgetStage
      | uidIsDefinedArg (state st) u = st |> modify forgetStage
      | otherwise = st |> modify (rememberLine line)
    check _ st (Arg arg _) = st |> modify (registerArg arg)
    check _ st (Env pairs) = st |> modify (\acc -> foldr (registerArg . fst) acc pairs)
    check _ st _ = st

    mark (State fails (Acc _ lines _)) = Map.foldl' (Seq.|>) fails (fmap fail lines)

    fail line = CheckFailure {..}
{-# INLINEABLE rule #-}

rememberStage :: Linenumber -> Acc -> Acc
rememberStage line (Acc _ lines args) = Acc line lines args

forgetStage :: Acc -> Acc
forgetStage (Acc stage lines args) = Acc stage (lines |> Map.delete stage) args

rememberLine :: Linenumber -> Acc -> Acc
rememberLine line (Acc stage lines args) = Acc stage (lines |> Map.insert stage line) args

getUid :: Text.Text -> Text.Text
getUid t
  | ":" `Text.isInfixOf` t = u (Text.splitOn ":" t)
  | otherwise = t
  where
    u [] = ""
    u (h : _) = h

uidIsDefinedArg :: Acc -> Text.Text -> Bool
uidIsDefinedArg (Acc _ _ args) u = any (`varInUid` u) args
  where
    varInUid :: Text.Text -> Text.Text -> Bool
    varInUid var uid =
      (Text.pack "${" <> var <> Text.pack "}") `Text.isInfixOf` uid
        || (Text.pack "$" <> var) `Text.isInfixOf` uid

registerArg :: Text.Text -> Acc -> Acc
registerArg arg (Acc line lines args) = Acc line lines (Set.insert arg args)
