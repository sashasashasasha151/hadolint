-- | A boolean that is tracked per build stage and inherited by stages that
-- are built @FROM@ an earlier stage.
--
-- DL3042 uses it for "PIP_NO_CACHE_DIR is set", DL3045 for "WORKDIR is set".
-- Both rules used to carry their own copy of this logic; this module is the
-- single definition they share.
module Hadolint.Rule.Common.StageFlag
  ( StageFlag,
    noStage,
    enterStage,
    setFlag,
    isFlagSet,
  )
where

import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Language.Docker.Syntax

-- | The name of a build stage: its alias, or its image name when it has no
-- alias. It is 'None' before the first @FROM@ (for example within an
-- @ONBUILD@ context).
data Stage
  = Stage Text
  | None
  deriving (Eq, Ord)

-- | The current stage and the flag of every stage seen so far.
data StageFlag
  = StageFlag {current :: Stage, flags :: Map Stage Bool}
  | NoStage

-- | The state before any instruction.
noStage :: StageFlag
noStage = NoStage

-- | Enters the stage started by a @FROM@ instruction. A stage built on top
-- of a previous stage inherits that stage's flag.
enterStage :: BaseImage -> StageFlag -> StageFlag
enterStage BaseImage {alias, image} NoStage =
  StageFlag {current = stageOf alias image, flags = mempty}
enterStage BaseImage {alias, image} StageFlag {flags} =
  StageFlag
    { current = newStage,
      flags = Map.insert newStage parentValue flags
    }
  where
    newStage = stageOf alias image
    parentValue = fromMaybe False (Map.lookup (Stage (imageName image)) flags)

stageOf :: Maybe ImageAlias -> Image -> Stage
stageOf (Just als) _ = Stage (unImageAlias als)
stageOf Nothing image = Stage (imageName image)

-- | Sets the flag of the current stage.
setFlag :: StageFlag -> StageFlag
setFlag NoStage = StageFlag {current = None, flags = Map.singleton None True}
setFlag StageFlag {current, flags} =
  StageFlag {current, flags = Map.insert current True flags}

-- | Whether the flag of the current stage is set.
isFlagSet :: StageFlag -> Bool
isFlagSet NoStage = False
isFlagSet StageFlag {current, flags} = Map.lookup current flags == Just True
