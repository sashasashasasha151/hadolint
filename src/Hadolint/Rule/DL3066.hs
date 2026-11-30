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

-- | Instructions before the first FROM are filed under stage line 0, which
-- is not the line of any instruction.
initial :: Acc
initial = Acc 0 Map.empty Set.empty

rule :: Rule args
rule = deferredRule check initial mark
  where
    code = "DL3066"
    severity = DLInfoC
    message = "Non-numeric user-id may not be resolvable by host system"

    check line acc (From _) = acc |> forgetStage |> rememberStage line
    check line acc (User u)
      | Text.all Char.isDigit $ getUid u = forgetStage acc
      | uidIsDefinedArg acc u = forgetStage acc
      | otherwise = rememberLine line acc
    check _ acc (Arg arg _) = registerArg arg acc
    check _ acc (Env pairs) = foldr (registerArg . fst) acc pairs
    check _ acc _ = acc

    mark (Acc _ lines _) = Map.foldl' (Seq.|>) Seq.empty (fmap fail lines)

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
