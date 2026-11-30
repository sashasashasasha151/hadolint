module Hadolint.Lint
  ( lintIO,
    lint,
    lintNonEmpty,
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
  return $ lintNonEmpty config parsedFiles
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
lint config parsedFiles = lintTraversable Parallel.parList config parsedFiles

-- | Like 'lint', but statically guarantees one result per input file, so the
-- result is non-empty whenever the input is.
lintNonEmpty ::
  Configuration ->
  NonEmpty.NonEmpty (Text, Either Error Dockerfile) ->
  NonEmpty.NonEmpty (Format.Result Text DockerfileError)
lintNonEmpty = lintTraversable Parallel.parTraversable

lintTraversable ::
  Functor t =>
  (Parallel.Strategy (Format.Result Text DockerfileError) -> Parallel.Strategy (t (Format.Result Text DockerfileError))) ->
  Configuration ->
  t (Text, Either Error Dockerfile) ->
  t (Format.Result Text DockerfileError)
lintTraversable parallel config parsedFiles = results `Parallel.using` parallel Parallel.rseq
  where
    results =
      fmap
        ( \(name, parseResult) ->
            Format.toResult name (fmap (analyze config) parseResult)
        )
        parsedFiles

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
