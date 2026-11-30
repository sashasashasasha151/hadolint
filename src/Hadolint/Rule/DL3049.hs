module Hadolint.Rule.DL3049 (rule) where

import Data.Map qualified as Map
import Data.Sequence qualified as Seq
import Data.Set qualified as Set
import Data.Text qualified as Text
import Hadolint.Rule
import Language.Docker.Syntax

rule :: LabelSchema -> Rule args
rule labelschema = mconcat $ fmap missingLabelRule (Map.keys labelschema)
{-# INLINEABLE rule #-}

data StageID = StageID
  { name :: BaseImage,
    line :: Linenumber
  }
  deriving (Eq, Ord, Show)

-- | What is known about a stage so far. Every stage seen has exactly one.
data StageStatus
  = -- | The stage defines the label, or inherits it from a good stage.
    Good
  | -- | The stage lacks the label, but a later stage that copies from it
    -- defines it, so it is not reported.
    Silent
  | -- | The stage lacks the label and will be reported.
    Bad
  deriving (Eq, Show)

data Acc
  = Acc StageID (Map.Map StageID StageStatus)
  | Empty
  deriving (Show)

stagesWith :: StageStatus -> Map.Map StageID StageStatus -> Set.Set StageID
stagesWith status = Map.keysSet . Map.filter (== status)

-- missingLabelRule
--
-- triggers on a `FROM` instruction when label `label` is not defined within
-- that stage. Tracks defined labels through multi stage builds
missingLabelRule :: LabelName -> Rule args
missingLabelRule label = veryCustomRule check (emptyState Empty) markFailure
  where
    code = "DL3049"
    severity = DLInfoC
    message = "Label `" <> label <> "` is missing."
    check line state (From img) =
      state |> modify (currentStage (StageID img line))
    check _ state (Copy (CopyArgs _ _) (CopyFlags _ _ _ _ (CopySource src) _)) =
      state |> modify (markSilentByAlias src)
    check _ state (Label pairs)
      | label `elem` fmap fst pairs =
          state
            |> modify (markSilentByAlias (getCurrentStageName state))
            |> modify markGood
      | otherwise = state
    check _ state _ = state

    markFailure :: State Acc -> Failures
    markFailure (State fails (Acc _ stages)) =
      Set.foldl' (Seq.|>) fails (Set.map markFail (stagesWith Bad stages))
    markFailure st = failures st

    markFail (StageID _ line) = CheckFailure {..}

currentStage :: StageID -> Acc -> Acc
currentStage stageid Empty = Acc stageid (Map.singleton stageid Bad)
currentStage stageid (Acc _ stages)
  | not $ Set.null (Set.filter (predicate stageid) (stagesWith Good stages)) =
      Acc stageid (stages |> Map.insert stageid Good)
  | otherwise = Acc stageid (stages |> Map.insert stageid Bad)
  where
    predicate (StageID _ _) (StageID BaseImage {alias = Nothing} _) = False
    predicate (StageID BaseImage {image} _) (StageID BaseImage {alias = Just als} _) =
      unImageAlias als == imageName image

markGood :: Acc -> Acc
markGood Empty = Empty
markGood (Acc stageid stages) = Acc stageid (stages |> Map.insert stageid Good)

markSilentByAlias :: Text.Text -> Acc -> Acc
markSilentByAlias _ Empty = Empty
markSilentByAlias silentname (Acc stageid stages) =
  Acc stageid (Map.mapWithKey silence stages)
  where
    silence sid Bad | byName sid = Silent
    silence _ status = status
    byName (StageID BaseImage {alias = Nothing} _) = False
    byName (StageID BaseImage {alias = Just als} _) = unImageAlias als == silentname

getCurrentStageName :: State Acc -> Text.Text
getCurrentStageName (State _ (Acc (StageID BaseImage {image, alias = Nothing} _) _)) = imageName image
getCurrentStageName (State _ (Acc (StageID BaseImage {alias = Just als} _) _)) = unImageAlias als
getCurrentStageName _ = ""
