module Hadolint.Rule.DL3057 (rule) where

import qualified Data.Map as Map
import qualified Data.Sequence as Seq
import qualified Data.Set as Set
import qualified Data.Text as Text
import Hadolint.Rule
import Language.Docker.Syntax


data StageID = StageID
  { src :: Text.Text,
    name :: Text.Text,
    line :: Linenumber
  } deriving (Show, Eq, Ord)

-- | Whether a stage has a HEALTHCHECK (or inherits one). Every stage seen has
-- exactly one status.
data StageStatus = Good | Bad
  deriving (Eq, Show)

data Acc
  = Acc StageID (Map.Map StageID StageStatus)
  | Empty
  deriving (Show)

stagesWith :: StageStatus -> Map.Map StageID StageStatus -> Set.Set StageID
stagesWith status = Map.keysSet . Map.filter (== status)

rule :: Rule args
rule = veryCustomRule check (emptyState Empty) markFailures
  where
    code = "DL3057"
    severity = DLIgnoreC
    message = "`HEALTHCHECK` instruction missing."

    check line state (From BaseImage {image, alias = Just als}) =
      state |> modify
                  ( currentStage
                      (imageName image)
                      (StageID (imageName image) (unImageAlias als) line)
                  )
    check line state (From BaseImage {image, alias = Nothing}) =
      state |> modify
                  ( currentStage
                      (imageName image)
                      (StageID (imageName image) (imageName image) line)
                  )
    check _ state (Healthcheck _) = state |> modify goodStage
    check _ state _ = state

    markFailures :: State Acc -> Failures
    markFailures (State fails (Acc _ stages)) =
      Set.foldl' (Seq.|>) fails (Set.map makeFail (stagesWith Bad stages))
    markFailures st = failures st
    makeFail (StageID _ _ line) = CheckFailure {..}
{-# INLINEABLE rule #-}

currentStage :: Text.Text -> StageID -> Acc -> Acc
currentStage src stageid (Acc _ stages)
    | not $ Set.null (Set.filter (predicate src) (stagesWith Good stages)) =
        Acc stageid (stages |> Map.insert stageid Good)
    | otherwise = Acc stageid (stages |> Map.insert stageid Bad)
  where
    predicate n0 StageID {name = n1} = n1 == n0
currentStage _ stageid Empty = Acc stageid (Map.singleton stageid Bad)

goodStage :: Acc -> Acc
goodStage (Acc stageid stages) =
  let nowGood = recurseGood (stagesWith Bad stages) stageid
   in Acc
        stageid
        ( Set.foldr (`Map.insert` Good) stages nowGood
            |> Map.insert stageid Good
        )
  where
    predicate StageID { src = s1 } StageID { name = n1 } = n1 == s1

    recurseGood :: Set.Set StageID -> StageID -> Set.Set StageID
    recurseGood bad sid = do
      let g1 = Set.filter (predicate sid) bad  -- bad stages to be marked good
          b1 = Set.difference bad g1  -- bad stages not to be marked good
       in if Set.null g1
            then g1
            else Set.union g1 $ Set.unions $ Set.map (recurseGood b1) g1

goodStage Empty = Empty
