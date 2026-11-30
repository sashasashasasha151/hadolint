module Hadolint.Rule.DL3010 (rule) where

import Data.Foldable (toList)
import Data.Function ((&))
import Data.List.NonEmpty (NonEmpty)
import Data.Sequence qualified as Seq
import Data.Set qualified as Set
import Data.Text qualified as Text
import Hadolint.Rule
import Hadolint.Shell qualified as Shell
import Language.Docker.Syntax

-- | The archives copied into the current stage, and the ones of them that
-- were extracted by a later `RUN`. Both start out empty.
data Acc = Acc
  { archives :: Set.Set (Linenumber, Text.Text),
    extracted :: Set.Set (Linenumber, Text.Text)
  }

initial :: Acc
initial = Acc Set.empty Set.empty

rule :: Rule Shell.ParsedShell
rule = deferredRule check initial markFailures
  where
    code = "DL3010"
    severity = DLInfoC
    message = "Use `ADD` for extracting archives into an image"

    check _ _ (From _) = initial
    check line acc (Copy (CopyArgs srcs tgt) (CopyFlags _ _ _ _ NoSource _)) =
      rememberArchives line srcs tgt acc
    check _ acc (Run (RunArgs args _)) =
      markExtracted (foldArguments (getExtractedArchives (archives acc)) args) acc
    check _ acc _ = acc

    markFailures :: Acc -> Failures
    markFailures (Acc _ e) =
      Set.foldl' (Seq.|>) Seq.empty (Set.map makeFail e)

    makeFail :: (Linenumber, Text.Text) -> CheckFailure
    makeFail (line, _) = CheckFailure {..}
{-# INLINEABLE rule #-}

extractsThisArchive :: (Linenumber, Text.Text) -> Shell.Command -> Bool
extractsThisArchive (_, archive) cmd =
  (isTarExtractCommand cmd || isUnzipCommand cmd) && archive `elem` arguments
  where
    arguments = map basename $ Shell.getArgsNoFlags cmd

getExtractedArchives ::
  Set.Set (Linenumber, Text.Text) ->
  Shell.ParsedShell ->
  Set.Set (Linenumber, Text.Text)
getExtractedArchives archives shell =
  Set.filter
    (\a -> any (extractsThisArchive a) cmds)
    archives
  where
    cmds = Shell.presentCommands shell

isTarExtractCommand :: Shell.Command -> Bool
isTarExtractCommand cmd@(Shell.Command name _ _) =
  name == "tar" && (any longExtractFlags args || any shortExtractFlags args)
  where
    longExtractFlags f = f `elem` ["--extract", "--get"]
    shortExtractFlags f = "-" `Text.isPrefixOf` f && "x" `Text.isInfixOf` f
    args = Shell.getArgs cmd

isUnzipCommand :: Shell.Command -> Bool
isUnzipCommand (Shell.Command name _ _) =
  name
    `elem` [ "unzip",
             "gunzip",
             "bunzip2",
             "unlzma",
             "unxz",
             "zgz",
             "uncompress",
             "zcat",
             "gzcat"
           ]

markExtracted :: Set.Set (Linenumber, Text.Text) -> Acc -> Acc
markExtracted exarcv Acc {archives, extracted} =
  Acc {archives, extracted = Set.union exarcv extracted}

rememberArchives ::
  Linenumber ->
  NonEmpty SourcePath ->
  TargetPath ->
  Acc ->
  Acc
rememberArchives line paths target Acc {archives, extracted} =
  if isArchive $ unTargetPath target
    then
      Acc
        { archives =
            Set.insert (line, basename $ unTargetPath target) archives,
          extracted
        }
    else
      Acc
        { archives =
            paths
              & toList
              & map (basename . unSourcePath)
              & Set.fromList
              & Set.filter isArchive
              & Set.map (line,)
              & Set.union archives,
          extracted
        }

basename :: Text.Text -> Text.Text
basename = Text.takeWhileEnd (\c -> c /= '/' && c /= '\\') . dropQuotes

isArchive :: Text.Text -> Bool
isArchive src =
  any (`Text.isSuffixOf` dropQuotes src) archiveFileFormatExtensions
