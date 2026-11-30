module Hadolint.Rule.DL4001 (rule) where

import qualified Data.Set as Set
import Hadolint.Rule
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax (Instruction (..), RunArgs (..))


-- | The download tools this rule looks for.
data Tool = Curl | Wget
  deriving (Eq, Ord)

rule :: Rule Shell.ParsedShell
rule = dl4001 <> onbuild dl4001

dl4001 :: Rule Shell.ParsedShell
dl4001 = customRule check (emptyState Set.empty)
  where
    code = "DL4001"
    severity = DLWarningC
    message = "Either use Wget or Curl but not both"

    check line st (Run (RunArgs args _)) =
      let newArgs = foldArguments extractCommands args
          newState = st |> modify (Set.union newArgs)
       in if not (Set.null newArgs) && bothTools (state newState)
            then newState |> addFail (CheckFailure {..})
            else newState
    -- Reset the state for each stage
    check _ st From {} = st |> replaceWith Set.empty
    check _ st _ = st
{-# INLINEABLE rule #-}

extractCommands :: Shell.ParsedShell -> Set.Set Tool
extractCommands args =
  Set.fromList
    [ tool
      | w <- Shell.findCommandNames args,
        Just tool <- [toTool w]
    ]
  where
    toTool "curl" = Just Curl
    toTool "wget" = Just Wget
    toTool _ = Nothing

bothTools :: Set.Set Tool -> Bool
bothTools tools = Curl `Set.member` tools && Wget `Set.member` tools
