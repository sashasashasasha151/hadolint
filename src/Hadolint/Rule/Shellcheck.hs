module Hadolint.Rule.Shellcheck (rule) where

import qualified Data.Map as Map
import qualified Data.Set as Set
import qualified Data.Text as Text
import Hadolint.Rule
import qualified Hadolint.Shell
import Hadolint.Pragma (parseShell)
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax
import qualified ShellCheck.Interface


-- | The shell options of the stage being linted are kept only in 'opts'. The
-- options of the stages before it are in 'earlierStageOpts', keyed by stage
-- index, so that a stage built `FROM` an earlier one can inherit them.
data Acc
  = Acc
      { opts :: Shell.ShellOpts,
        defaultOpts :: Shell.ShellOpts,
        stageIdx :: Int,
        earlierStageOpts :: Map.Map Int Shell.ShellOpts,
        stages :: Map.Map Int Text.Text
      }
  | Empty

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
    getFailures line args s = foldArguments (runShellCheck line (opts s)) args

    runShellCheck line options script =
      Set.fromList
        [ toFailure line c
          | c <- Shell.shellcheck options script
        ]
{-# INLINEABLE scrule #-}

newStage :: BaseImage -> Acc -> Acc
newStage BaseImage {..} Empty =
  Acc
    { opts = Shell.defaultShellOpts,
      defaultOpts = Shell.defaultShellOpts,
      stageIdx = 0,
      earlierStageOpts = Map.empty,
      stages = fromAlias alias
    }
  where
    fromAlias Nothing = Map.empty
    fromAlias (Just a) = Map.singleton 0 (unImageAlias a)
newStage BaseImage {..} Acc {..} =
  Acc
    { opts = inherited,
      defaultOpts,
      stageIdx = stageIdx + 1,
      earlierStageOpts = finished,
      stages = fromAlias (stageIdx + 1) alias
    }
  where
    finished = Map.insert stageIdx opts earlierStageOpts
    -- A stage built from an earlier stage starts with that stage's options.
    inherited =
      case Map.lookupMin (Map.filter (== imageName image) stages) of
        Nothing -> defaultOpts
        Just (idx, _) -> Map.findWithDefault defaultOpts idx finished
    fromAlias _ Nothing = stages
    fromAlias idx (Just a) = Map.insert idx (unImageAlias a) stages

-- | The state before the first `FROM`, with the given options.
beforeFirstStage :: Shell.ShellOpts -> Shell.ShellOpts -> Acc
beforeFirstStage current defaults =
  Acc
    { opts = current,
      defaultOpts = defaults,
      stageIdx = 0,
      earlierStageOpts = Map.empty,
      stages = Map.empty
    }

-- | Changes the options of the current stage.
modifyOpts :: (Shell.ShellOpts -> Shell.ShellOpts) -> Acc -> Acc
modifyOpts f Empty = beforeFirstStage (f Shell.defaultShellOpts) Shell.defaultShellOpts
modifyOpts f acc@Acc {opts} = acc {opts = f opts}

addVars :: [Text.Text] -> Acc -> Acc
addVars vars = modifyOpts (Shell.addVars vars)

setShell :: Text.Text -> Acc -> Acc
setShell sh = modifyOpts (Shell.setShell sh)

shellPragma :: Text.Text -> Acc -> Acc
shellPragma sh Empty =
  let newOpts = Shell.setShell sh Shell.defaultShellOpts
   in beforeFirstStage newOpts newOpts
shellPragma sh acc = modifyOpts (Shell.setShell sh) acc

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
