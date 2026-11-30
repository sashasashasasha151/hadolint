module Hadolint.Rule.DL4001 (rule) where

import qualified Data.Set as Set
import Data.Maybe (mapMaybe)
import qualified Data.Text as Text
import Hadolint.Rule
import qualified Hadolint.Shell as Shell
import Language.Docker.Syntax (Instruction (..), RunArgs (..))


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
       in if Set.size newArgs > 0 && Set.size (state newState) >= 2
            then newState |> addFail (CheckFailure {..})
            else newState
    -- Reset the state for each stage
    check _ st From {} = st |> replaceWith Set.empty
    check _ st _ = st
{-# INLINEABLE rule #-}

-- | The download tools this rule tells apart. Using both in one stage is
-- what the rule reports, so "both" is simply a set with two members.
data Downloader
  = Curl
  | Wget
  deriving (Eq, Ord)

downloader :: Text.Text -> Maybe Downloader
downloader "curl" = Just Curl
downloader "wget" = Just Wget
downloader _ = Nothing

extractCommands :: Shell.ParsedShell -> Set.Set Downloader
extractCommands args =
  Set.fromList (mapMaybe downloader (Shell.findCommandNames args))
