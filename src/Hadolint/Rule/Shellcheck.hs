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


-- | What the rule knows about the shells of the build stages.
--
-- The options of the current stage are kept in 'opts' and nowhere else. The
-- options of the stages before it are in 'earlierOpts'; the current stage is
-- added to that map only when the next stage begins. There is therefore no
-- second copy of the current options that an update could forget.
data Acc
  = Acc
      { -- | The options in effect in the current stage.
        opts :: Shell.ShellOpts,
        -- | The options a stage starts with if it does not build on an
        -- earlier stage.
        defaultOpts :: Shell.ShellOpts,
        -- | The index of the current stage.
        stageIdx :: Int,
        -- | The options each earlier stage ended with, by stage index.
        earlierOpts :: Map.Map Int Shell.ShellOpts,
        -- | The aliases of the stages seen so far, by stage index.
        stages :: Map.Map Int Text.Text
      }
  | -- | Nothing relevant has been seen yet.
    Empty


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
    check line st (Run (RunArgs args@(ArgumentsText _) _)) =
      case getFailures line args (state st) of
        Just failure -> st |> addFail failure
        Nothing -> st
    check _ st (Run (RunArgs (ArgumentsList _) _)) = st
    check _ st _ = st

    getFailures line args Empty = foldArguments (runShellCheck line Shell.defaultShellOpts) args
    getFailures line args s = foldArguments (runShellCheck line (opts s)) args

    -- Of the findings ShellCheck has for one RUN instruction, only the last
    -- one is reported. This is what the rule has always done (it used to
    -- collect the findings in a set that compared them by line number alone,
    -- so they all counted as the same element) and it is kept as it is here.
    -- See "Suspected bugs" in INVARIANTS.md.
    runShellCheck line options script =
      lastMaybe
        [ toFailure line c
          | c <- Shell.shellcheck options script
        ]

    lastMaybe = foldl (\_ x -> Just x) Nothing
{-# INLINEABLE scrule #-}

newStage :: BaseImage -> Acc -> Acc
newStage BaseImage {..} Empty =
  Acc
    { opts = Shell.defaultShellOpts,
      defaultOpts = Shell.defaultShellOpts,
      stageIdx = 0,
      earlierOpts = Map.empty,
      stages = fromAlias alias
    }
  where
    fromAlias Nothing = Map.empty
    fromAlias (Just a) = Map.singleton 0 (unImageAlias a)
newStage BaseImage {..} Acc {..} =
  Acc
    { opts = inheritedOpts,
      defaultOpts,
      stageIdx = stageIdx + 1,
      earlierOpts = finishedOpts,
      stages = fromAlias (stageIdx + 1) alias
    }
  where
    -- The stage that ends here now counts as an earlier stage.
    finishedOpts = Map.insert stageIdx opts earlierOpts

    -- A stage that builds on an earlier stage starts with the options that
    -- stage ended with. If several stages share the alias, the first counts.
    inheritedOpts =
      case Map.keys (Map.filter (== imageName image) stages) of
        [] -> defaultOpts
        idx : _ -> Map.findWithDefault defaultOpts idx finishedOpts

    fromAlias _ Nothing = stages
    fromAlias idx (Just a) = Map.insert idx (unImageAlias a) stages

addVars :: [Text.Text] -> Acc -> Acc
addVars vars Empty =
  Acc
    { opts =
        Shell.ShellOpts
          { shellName = Shell.shellName Shell.defaultShellOpts,
            envVars = Shell.envVars Shell.defaultShellOpts <> Set.fromList vars
          },
      defaultOpts = Shell.defaultShellOpts,
      stageIdx = 0,
      earlierOpts = Map.empty,
      stages = Map.empty
    }
addVars vars Acc {..} =
  Acc
    { opts =
        Shell.ShellOpts
          { shellName = Shell.shellName opts,
            envVars = Shell.envVars opts <> Set.fromList vars
          },
      ..
    }

setShell :: Text.Text -> Acc -> Acc
setShell sh Empty =
  Acc
    { opts =
        Shell.ShellOpts
          { shellName = sh,
            envVars = Shell.envVars Shell.defaultShellOpts
          },
      defaultOpts = Shell.defaultShellOpts,
      stageIdx = 0,
      earlierOpts = Map.empty,
      stages = Map.empty
    }
setShell sh Acc {..} =
  Acc
    { opts =
        Shell.ShellOpts
          { shellName = sh,
            envVars = Shell.envVars opts
          },
      ..
    }

shellPragma :: Text.Text -> Acc -> Acc
shellPragma sh Empty = do
  let newOpts =
        Shell.ShellOpts
          { shellName = sh,
            envVars = Shell.envVars Shell.defaultShellOpts
          }
   in
    Acc
      { opts = newOpts,
        defaultOpts = newOpts,
        stageIdx = 0,
        earlierOpts = Map.empty,
        stages = Map.empty
      }
shellPragma sh Acc {..} =
  Acc
    { opts =
        Shell.ShellOpts
          { shellName = sh,
            envVars = Shell.envVars opts
          },
      ..
    }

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
