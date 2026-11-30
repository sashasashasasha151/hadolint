module Hadolint.Lint
  ( lintIO,
    lint,
    analyze,
    DockerfileSource (..),
    readDockerfileSource,
    dockerfileSourceName,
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


-- | Where the text of a Dockerfile comes from.
--
-- On the command line the file name @-@ stands for standard input. That
-- convention is resolved once, by 'readDockerfileSource'; from there on
-- standard input is its own case and cannot be mistaken for a file path.
data DockerfileSource
  = StandardInput
  | DockerfilePath FilePath
  deriving (Eq, Show)

-- | Reads a source as given by the user: @-@ is standard input, everything
-- else is the path of a Dockerfile.
readDockerfileSource :: String -> DockerfileSource
readDockerfileSource "-" = StandardInput
readDockerfileSource path = DockerfilePath path

-- | The name under which a source appears in reports.
dockerfileSourceName :: DockerfileSource -> Text
dockerfileSourceName StandardInput = Text.pack "-"
dockerfileSourceName (DockerfilePath path) = Text.pack path


-- | Performs the process of parsing the dockerfile and analyzing it with all
-- the applicable rules, depending on the list of ignored rules.
--
-- There is one result for each source, in the same order.
lintIO ::
  Configuration ->
  NonEmpty.NonEmpty DockerfileSource ->
  IO (NonEmpty.NonEmpty (Format.Result Text DockerfileError))
lintIO config dFiles = do
  parsedFiles <- mapM parseFile dFiles
  return $ lint config parsedFiles
  where
    parseFile :: DockerfileSource -> IO (Text, Either Error Dockerfile)
    parseFile source = do
      res <- case source of
        StandardInput -> Docker.parseStdin
        DockerfilePath path -> Docker.parseFile path
      return (dockerfileSourceName source, res)

-- | Analyzes every parsed Dockerfile. The container is kept as it is, so a
-- non-empty collection of inputs gives a non-empty collection of results.
lint ::
  Traversable t =>
  Configuration ->
  t (Text, Either Error Dockerfile) ->
  t (Format.Result Text DockerfileError)
lint config parsedFiles = gather results `Parallel.using` parallelRun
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
