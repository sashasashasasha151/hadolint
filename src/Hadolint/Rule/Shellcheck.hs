module Hadolint.Rule.Shellcheck (rule) where

import qualified Data.Map as Map
import qualified Data.Maybe as Maybe
import qualified Data.Set as Set
import qualified Data.Text as Text
import Hadolint.Rule
import Hadolint.Pragma (parseShell)
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax
import qualified ShellCheck.Interface


-- | What the rule has seen so far: nothing at all, or some instructions.
data Acc
  = Started Stages
  | Empty

-- | The shell options of the stage the rule is in, and what it needs to
-- remember of earlier stages.
--
-- The options of the current stage are stored once, in 'opts'. They are
-- copied into 'finished' when the stage ends, so there are no two copies that
-- could disagree while the stage is still being read.
data Stages = Stages
  { -- | options in effect in the current stage
    opts :: Shell.ShellOpts,
    -- | options a stage starts with unless it is based on an earlier stage
    defaultOpts :: Shell.ShellOpts,
    -- | alias of the current stage, if it has one
    currentAlias :: Maybe Text.Text,
    -- | options each earlier stage ended with, by alias. Of several stages
    -- with the same alias, the first one is kept.
    finished :: Map.Map Text.Text Shell.ShellOpts
  }

-- | The state before any shell pragma or stage has changed anything.
initialStages :: Stages
initialStages =
  Stages
    { opts = Shell.defaultShellOpts,
      defaultOpts = Shell.defaultShellOpts,
      currentAlias = Nothing,
      finished = Map.empty
    }


rule :: Rule Shell.ParsedShell
rule = scrule <> onbuild scrule
{-# INLINEABLE rule #-}

scrule :: Rule Shell.ParsedShell
scrule = customRule check (emptyState Empty)
  where
    check _ st (From bi) = st |> modify (newStage bi)
    check _ st (Arg name _) = st |> modify (addVars [name])
    check _ st (Env pairs) = st |> modify (addVars (map fst pairs))
    check _ st (Shell args) =
      st |> modify (setShell (foldArguments Shell.original args))
    check _ st (Comment com) =
      case Hadolint.Pragma.parseShell com of
        Just sh -> st |> modify (shellPragma sh)
        _ -> st
    check line st (Run (RunArgs args@(ArgumentsText _) _)) = getFailures line args (state st) |> foldr addFail st
    check _ st (Run (RunArgs (ArgumentsList _) _)) = st
    check _ st _ = st

    getFailures line args Empty = foldArguments (runShellCheck line Shell.defaultShellOpts) args
    getFailures line args (Started s) = foldArguments (runShellCheck line (opts s)) args

    runShellCheck line options script =
      Set.fromList
        [ toFailure line c
          | c <- Shell.shellcheck options script
        ]
{-# INLINEABLE scrule #-}

-- | Enter a new stage. It starts with the options the stage it is based on
-- ended with, or with the default options if it is based on an image.
newStage :: BaseImage -> Acc -> Acc
newStage BaseImage {image, alias} acc =
  Started
    Stages
      { opts = Maybe.fromMaybe defaultOpts (Map.lookup (imageName image) known),
        defaultOpts,
        currentAlias = unImageAlias <$> alias,
        finished = known
      }
  where
    Stages {opts = endingOpts, defaultOpts, currentAlias, finished} = stagesOf acc
    -- the stage that ends here can be referred to by its alias from now on
    known = case currentAlias of
      Just name | name `Map.notMember` finished -> Map.insert name endingOpts finished
      _ -> finished

addVars :: [Text.Text] -> Acc -> Acc
addVars vars = modifyOpts (Shell.addVars vars)

setShell :: Text.Text -> Acc -> Acc
setShell sh = modifyOpts (Shell.setShell sh)

-- | A shell pragma sets the shell of the current stage. If it is the very
-- first thing in the Dockerfile, it sets the default for all stages as well.
shellPragma :: Text.Text -> Acc -> Acc
shellPragma sh Empty = Started initialStages {opts = newOpts, defaultOpts = newOpts}
  where
    newOpts = Shell.setShell sh Shell.defaultShellOpts
shellPragma sh acc = setShell sh acc

-- | Change the options of the current stage.
modifyOpts :: (Shell.ShellOpts -> Shell.ShellOpts) -> Acc -> Acc
modifyOpts f acc = Started stages {opts = f (opts stages)}
  where
    stages = stagesOf acc

stagesOf :: Acc -> Stages
stagesOf Empty = initialStages
stagesOf (Started stages) = stages

-- | Converts ShellCheck errors into our own errors type
toFailure :: Linenumber ->
  ShellCheck.Interface.PositionedComment ->
  CheckFailure
toFailure line c =
  CheckFailure
    { code = RuleCode $ Text.pack ("SC" ++ show (code c)),
      severity = getDLSeverity $ severity c,
      message = Text.pack (message c),
      line = line
    }
  where
    severity pc =
      ShellCheck.Interface.cSeverity $ ShellCheck.Interface.pcComment pc
    code pc = ShellCheck.Interface.cCode $ ShellCheck.Interface.pcComment pc
    message pc =
      ShellCheck.Interface.cMessage $ ShellCheck.Interface.pcComment pc

getDLSeverity :: ShellCheck.Interface.Severity -> DLSeverity
getDLSeverity s =
  case s of
    ShellCheck.Interface.WarningC -> DLWarningC
    ShellCheck.Interface.InfoC -> DLInfoC
    ShellCheck.Interface.StyleC -> DLStyleC
    _ -> DLErrorC
