module Hadolint.Lint
  ( lintIO,
    lint,
    analyze,
    TrustedRegistry,
    DockerfileSource (..),
    readDockerfileSource,
  )
where

import Data.Text (Text)
import Hadolint.Finding (Findings, fromCheckFailure)
import Hadolint.Config.Configuration (Configuration (..))
import Hadolint.Rule (DLSeverity (..), CheckFailure (..), Failures)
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

-- | Reads a Dockerfile argument the way it is given on the command line:
-- @-@ stands for the standard input, everything else is a file name.
readDockerfileSource :: String -> DockerfileSource
readDockerfileSource "-" = Stdin
readDockerfileSource path = DockerfilePath path


-- | Performs the process of parsing the dockerfile and analyzing it with all
-- the applicable rules, depending on the list of ignored rules.
lintIO ::
  Configuration ->
  NonEmpty.NonEmpty DockerfileSource ->
  IO (NonEmpty.NonEmpty (Format.Result Text DockerfileError))
lintIO config dFiles = lint config <$> traverse parseFile dFiles
  where
    parseFile :: DockerfileSource -> IO (Text, Either Error Dockerfile)
    parseFile Stdin = do
      res <- Docker.parseStdin
      return (Text.pack "-", res)
    parseFile (DockerfilePath s) = do
      res <- Docker.parseFile s
      return (Text.pack s, res)

-- | One result for each parsed file, in the same container: the type does
-- not allow dropping, adding or reordering files.
lint ::
  Traversable t =>
  Configuration ->
  t (Text, Either Error Dockerfile) ->
  t (Format.Result Text DockerfileError)
lint config parsedFiles = fmap toResult parsedFiles `Parallel.using` parallelRun
  where
    toResult (name, parseResult) =
      Format.toResult name (fmap (analyze config) parseResult)
    parallelRun = Parallel.parTraversable Parallel.rseq

analyze :: Configuration -> Dockerfile -> Findings
analyze config dockerfile = fixer process
  where
    fixer = fixSeverity config
    process = Hadolint.Process.run config dockerfile

-- | Applies the configured severity overrides and turns the failures that
-- are still to be reported into findings. Failures of ignored rules and
-- failures whose severity is (still) 'DLIgnoreC' are dropped here.
fixSeverity ::
  Configuration ->
  Failures ->
  Findings
fixSeverity Configuration {..} =
  foldl' keepReported Seq.empty . fmap correctSeverity
  where
    correctSeverity =
      makeSeverity DLErrorC errorRules
        . makeSeverity DLWarningC warningRules
        . makeSeverity DLInfoC infoRules
        . makeSeverity DLStyleC styleRules

    makeSeverity s rules rule@CheckFailure {code} =
      if code `elem` rules
        then rule {severity = s}
        else rule

    keepReported findings failure =
      maybe findings (findings Seq.|>) (toFinding failure)

    toFinding failure@CheckFailure {code}
      | code `elem` ignoreRules = Nothing
      | otherwise = fromCheckFailure failure
