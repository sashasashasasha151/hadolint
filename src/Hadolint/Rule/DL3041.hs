module Hadolint.Rule.DL3041 (rule) where

import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Text qualified as Text
import Hadolint.Rule
import Hadolint.Rule.Common.StageVars qualified as StageVars
import Hadolint.Shell qualified as Shell
import Language.Docker.Syntax

rule :: Rule Shell.ParsedShell
rule = dl3041 <> onbuild dl3041
{-# INLINEABLE rule #-}

dl3041 :: Rule Shell.ParsedShell
dl3041 = customRule check (emptyState StageVars.noStage)
  where
    code = "DL3041"
    severity = DLWarningC
    message = "Specify version with `dnf install -y <package>-<version>`."

    check line st (Run (RunArgs a _))
      | foldArguments (all (packageVersionFixed (state st)) . dnfPackages) a
          && foldArguments (all moduleVersionFixed . dnfModules) a =
          st
      | otherwise = st |> addFail CheckFailure {..}
    check _ st (Env pairs) = st |> modify (StageVars.registerEnvs pairs)
    check _ st (Arg arg _) = st |> modify (StageVars.registerArg arg)
    check _ st (From bi) = st |> modify (StageVars.newStage bi)
    check _ st _ = st
{-# INLINEABLE dl3041 #-}

dnfCmds :: [Text.Text]
dnfCmds = ["dnf", "microdnf"]

dnfPackages :: Shell.ParsedShell -> [Text.Text]
dnfPackages args =
  [ arg
  | cmd <- Shell.presentCommands args,
    not (Shell.cmdsHaveArgs dnfCmds ["module", "group"] cmd),
    arg <- installFilter cmd
  ]

packageVersionFixed :: StageVars.Acc -> Text.Text -> Bool
packageVersionFixed acc package
  | length parts <= 1 = False -- No dashes, definitively no version
  | ".rpm" `Text.isSuffixOf` package = True -- rpm files always have a version
  | "$" `Text.isInfixOf` package = StageVars.envDefined acc package
  | otherwise = isVersionLike $ drop 1 parts
  where
    parts = Text.splitOn "-" package

isVersionLike :: [Text.Text] -> Bool
isVersionLike parts =
  case parts of
    [] -> False -- No parts after splitting by hyphen
    _ -> all partIsValid parts && any partStartsWithDigit parts
  where
    partIsValid = Text.all isVersionChar
    partStartsWithDigit part = case Text.uncons part of
      Just (c, _) -> isDigit c
      Nothing -> False -- Empty Text

isVersionChar :: Char -> Bool
isVersionChar c =
  isDigit c
    || isAsciiUpper c
    || isAsciiLower c
    || c `elem` ['.', '~', '^', '_', ':', '+', '*']

dnfModules :: Shell.ParsedShell -> [Text.Text]
dnfModules args =
  [ arg
  | cmd <- Shell.presentCommands args,
    Shell.cmdsHaveArgs dnfCmds ["module"] cmd,
    arg <- installFilter cmd
  ]

moduleVersionFixed :: Text.Text -> Bool
moduleVersionFixed = Text.isInfixOf ":"

installFilter :: Shell.Command -> [Text.Text]
installFilter cmd =
  [ arg
  | Shell.cmdsHaveArgs dnfCmds ["install"] cmd,
    arg <- Shell.getArgsNoFlags (Shell.dropFlagArg flagsWithValue cmd),
    arg /= "install",
    arg /= "module"
  ]

-- | dnf/microdnf options that take a value as a separate argument, which must
-- not be mistaken for a package (e.g. @--releasever 9@).
flagsWithValue :: [Text.Text]
flagsWithValue =
  [ "c",
    "config",
    "comment",
    "d",
    "debuglevel",
    "destdir",
    "disableplugin",
    "disablerepo",
    "downloaddir",
    "e",
    "enableplugin",
    "enablerepo",
    "errorlevel",
    "exclude",
    "forcearch",
    "installroot",
    "R",
    "randomwait",
    "releasever",
    "repo",
    "repofrompath",
    "repoid",
    "setopt",
    "x"
  ]

