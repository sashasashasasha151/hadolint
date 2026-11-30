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


-- | The shell options of the current stage are not stored separately: they are
-- the entry of 'stageOpts' at 'stageIdx' (see 'currentOpts'). That entry exists
-- from the moment the stage is created.
data Acc
  = Acc
      { defaultOpts :: Shell.ShellOpts,
        stageIdx :: Int,
        stageOpts :: Map.Map Int Shell.ShellOpts,
        stages :: Map.Map Int Text.Text
      }
  | Empty

-- | The shell options in effect in the current stage.
currentOpts :: Acc -> Shell.ShellOpts
currentOpts Empty = Shell.defaultShellOpts
currentOpts Acc {defaultOpts, stageIdx, stageOpts} =
  Map.findWithDefault defaultOpts stageIdx stageOpts

-- | Replaces the shell options of the current stage.
setCurrentOpts :: Shell.ShellOpts -> Acc -> Acc
setCurrentOpts newOpts acc@Acc {stageIdx, stageOpts} =
  acc {stageOpts = Map.insert stageIdx newOpts stageOpts}
setCurrentOpts newOpts Empty =
  Acc
    { defaultOpts = Shell.defaultShellOpts,
      stageIdx = 0,
      stageOpts = Map.singleton 0 newOpts,
      stages = Map.empty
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

    getFailures line args s = foldArguments (runShellCheck line (currentOpts s)) args

    runShellCheck line options script =
      Set.fromList
        [ toFailure line c
          | c <- Shell.shellcheck options script
        ]
{-# INLINEABLE scrule #-}

newStage :: BaseImage -> Acc -> Acc
newStage BaseImage {..} Empty =
  Acc
    { defaultOpts = Shell.defaultShellOpts,
      stageIdx = 0,
      stageOpts = Map.singleton 0 Shell.defaultShellOpts,
      stages = fromAlias alias
    }
  where
    fromAlias Nothing = Map.empty
    fromAlias (Just a) = Map.singleton 0 (unImageAlias a)
newStage BaseImage {..} Acc {..} =
  if Map.null (Map.filter (== imageName image) stages)
  then
    Acc
      { defaultOpts,
        stageIdx = stageIdx + 1,
        stageOpts = Map.insert (stageIdx + 1) defaultOpts stageOpts,
        stages = fromAlias (stageIdx + 1) alias
      }
  else do
  let idx = getIdx getList
      theOpts = toOpts ( Map.lookup idx stageOpts )
   in
      Acc
        { defaultOpts,
          stageIdx = stageIdx + 1,
          stageOpts = Map.insert (stageIdx + 1) theOpts stageOpts,
          stages = fromAlias (stageIdx + 1) alias
        }
  where
    fromAlias _ Nothing = stages
    fromAlias idx (Just a) = Map.insert idx (unImageAlias a) stages

    getIdx [] = 0
    getIdx [(k, _)] = k
    getIdx ((k, _):_:_) = k

    getList = Map.toList (Map.filter (== imageName image) stages)

    toOpts Nothing = defaultOpts
    toOpts (Just o) = o

addVars :: [Text.Text] -> Acc -> Acc
addVars vars acc =
  setCurrentOpts
    Shell.ShellOpts
      { shellName = Shell.shellName current,
        envVars = Shell.envVars current <> Set.fromList vars
      }
    acc
  where
    current = currentOpts acc

setShell :: Text.Text -> Acc -> Acc
setShell sh acc =
  setCurrentOpts
    Shell.ShellOpts
      { shellName = sh,
        envVars = Shell.envVars (currentOpts acc)
      }
    acc

-- | A shell pragma also changes the options that later stages start from when
-- it appears before the first `FROM`.
shellPragma :: Text.Text -> Acc -> Acc
shellPragma sh Empty =
  let newOpts =
        Shell.ShellOpts
          { shellName = sh,
            envVars = Shell.envVars Shell.defaultShellOpts
          }
   in Acc
        { defaultOpts = newOpts,
          stageIdx = 0,
          stageOpts = Map.singleton 0 newOpts,
          stages = Map.empty
        }
shellPragma sh acc = setShell sh acc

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
    ShellCheck.Interface.ErrorC -> DLErrorC
