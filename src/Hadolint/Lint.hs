module Hadolint.Lint
  ( lintIO,
    lint,
    analyze,
    DockerfileSource (..),
    readDockerfileSource,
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


-- | Where a Dockerfile is read from.
data DockerfileSource
  = Stdin
  | DockerfilePath FilePath
  deriving (Eq, Show)

-- | Reads a Dockerfile argument as given on the command line, where @-@
-- stands for standard input and anything else is a file name.
readDockerfileSource :: String -> DockerfileSource
readDockerfileSource "-" = Stdin
readDockerfileSource path = DockerfilePath path

-- | Performs the process of parsing the dockerfile and analyzing it with all
-- the applicable rules, depending on the list of ignored rules.
lintIO ::
  Configuration ->
  NonEmpty.NonEmpty DockerfileSource ->
  IO (NonEmpty.NonEmpty (Format.Result Text DockerfileError))
lintIO config dFiles = do
  parsedFiles <- mapM parseFile dFiles
  return $ lint config parsedFiles
  where
    parseFile :: DockerfileSource -> IO (Text, Either Error Dockerfile)
    parseFile Stdin = do
      res <- Docker.parseStdin
      return (Text.pack "-", res)
    parseFile (DockerfilePath s) = do
      res <- Docker.parseFile s
      return (Text.pack s, res)

-- | Lints every parsed file. There are exactly as many results as inputs, in
-- the same order, whatever container they come in.
lint ::
  Traversable t =>
  Configuration ->
  t (Text, Either Error Dockerfile) ->
  t (Format.Result Text DockerfileError)
lint config parsedFiles = gather results `Parallel.using` parallelRun
  where
    gather = fmap (uncurry Format.toResult)
    results = fmap (fmap (fmap (analyze config))) parsedFiles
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
