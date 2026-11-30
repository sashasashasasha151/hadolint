module Hadolint.Lint
  ( lintIO,
    lint,
    analyze,
    TrustedRegistry,
  )
where

import Data.Text (Text)
import Hadolint.Config.Configuration (Configuration (..))
import Hadolint.Rule (RuleCode, DLSeverity (..), CheckFailure (..), Failures)
import Language.Docker.Parser (DockerfileError, Error)
import Language.Docker.Syntax (Dockerfile)
import qualified Control.Parallel.Strategies as Parallel
import qualified Data.List.NonEmpty as NonEmpty
import qualified Data.Sequence as Seq
import qualified Data.Text as Text
import qualified Hadolint.Formatter.Format as Format
import qualified Hadolint.Process
import qualified Language.Docker as Docker


type TrustedRegistry = Text


-- | Performs the process of parsing the dockerfile and analyzing it with all
-- the applicable rules, depending on the list of ignored rules.
lintIO ::
  Configuration ->
  NonEmpty.NonEmpty FilePath ->
  IO (NonEmpty.NonEmpty (Format.Result Text DockerfileError))
lintIO config dFiles = do
  parsedFiles <- mapM parseFile dFiles
  return $ lintEach config parsedFiles
  where
    parseFile :: String -> IO (Text, Either Error Dockerfile)
    parseFile "-" = do
      res <- Docker.parseStdin
      return (Text.pack "-", res)
    parseFile s = do
      res <- Docker.parseFile s
      return (Text.pack s, res)

lint ::
  Configuration ->
  [(Text, Either Error Dockerfile)] ->
  [Format.Result Text DockerfileError]
lint = lintEach

-- | Lints every file of a container and gives the results back in a container
-- of the same shape: one result per file, in the same order. In particular a
-- non-empty list of files gives a non-empty list of results, which is what
-- 'lintIO' promises in its type.
lintEach ::
  Traversable t =>
  Configuration ->
  t (Text, Either Error Dockerfile) ->
  t (Format.Result Text DockerfileError)
lintEach config parsedFiles = gather results `Parallel.using` parallelRun
  where
    gather = fmap (uncurry Format.toResult)
    results =
      fmap
        (\(name, parseResult) -> (name, fmap (analyze config) parseResult))
        parsedFiles
    parallelRun = Parallel.parTraversable Parallel.rseq

analyze :: Configuration -> Dockerfile -> Failures
analyze config dockerfile = fixer process
  where
    fixer = fixSeverity config
    process = Hadolint.Process.run config dockerfile

fixSeverity ::
  Configuration ->
  Failures ->
  Failures
fixSeverity Configuration {..} =
  Seq.filter ignoredRules . Seq.mapWithIndex (const correctSeverity)
  where
    correctSeverity =
      makeSeverity DLErrorC errorRules
        . makeSeverity DLWarningC warningRules
        . makeSeverity DLInfoC infoRules
        . makeSeverity DLStyleC styleRules

    ignoredRules = ignoreFilter ignoreRules

    makeSeverity s rules rule@CheckFailure {code} =
      if code `elem` rules
        then rule {severity = s}
        else rule

    ignoreFilter :: [RuleCode] -> CheckFailure -> Bool
    ignoreFilter ignored CheckFailure {code, severity} =
      code `notElem` ignored && severity /= DLIgnoreC
