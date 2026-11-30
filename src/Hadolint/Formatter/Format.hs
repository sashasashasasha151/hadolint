module Hadolint.Formatter.Format
  ( OutputFormat (..),
    Destination (..),
    readDestination,
    Result (..),
    Outcome (..),
    errors,
    checks,
    Text.Megaparsec.Error.errorBundlePretty,
    errorMessage,
    errorMessageLine,
    errorPosition,
    errorPositionPretty,
    severityText,
    stripNewlines,
    readMaybeOutputFormat,
    toResult,
  )
where

import Data.Default
import Data.Sequence (Seq)
import Data.Text (Text)
import Prettyprinter (Pretty, pretty)
import Data.YAML
import Text.Megaparsec (TraversableStream (..), pstateSourcePos)
import Text.Megaparsec.Error
import Text.Megaparsec.Pos (SourcePos, sourcePosPretty)
import Text.Megaparsec.Stream (VisualStream)
import qualified Data.List.NonEmpty as NE
import qualified Data.Sequence as Seq
import qualified Data.Text as Text
import Hadolint.Finding
  ( Findings,
    Severity (..),
    SortedFindings,
    inLineOrder,
    sortByLine,
  )

data OutputFormat
  = Checkstyle
  | Codacy
  | CodeclimateJson
  | GitLabCodeclimateJson
  | Gnu
  | JUnit
  | Json
  | Sarif
  | SonarQube
  | TTY
  deriving (Eq, Show)

instance Pretty OutputFormat where
  pretty Checkstyle = "checkstyle"
  pretty Codacy = "codacy"
  pretty CodeclimateJson = "codeclimate"
  pretty GitLabCodeclimateJson = "gitlab_codeclimate"
  pretty Gnu = "gnu"
  pretty JUnit = "junit"
  pretty Json = "json"
  pretty Sarif = "sarif"
  pretty SonarQube = "sonarqube"
  pretty TTY = "tty"

instance Semigroup OutputFormat where
  _ <> f = f

instance Monoid OutputFormat where
  mempty = TTY

instance FromYAML OutputFormat where
  parseYAML = withOutputFormat pure

withOutputFormat ::
  (OutputFormat -> Parser a) ->
  Node Pos ->
  Parser a
withOutputFormat f v@(Scalar _ (SStr b)) =
  case readMaybeOutputFormat b of
    Just out -> f out
    Nothing -> typeMismatch "output format" v
withOutputFormat _ v = typeMismatch "output format" v

instance Default OutputFormat where
  def = TTY

readMaybeOutputFormat :: Text -> Maybe OutputFormat
readMaybeOutputFormat "checkstyle" = Just Checkstyle
readMaybeOutputFormat "codacy" = Just Codacy
readMaybeOutputFormat "codeclimate" = Just CodeclimateJson
readMaybeOutputFormat "gitlab_codeclimate" = Just GitLabCodeclimateJson
readMaybeOutputFormat "gnu" = Just Gnu
readMaybeOutputFormat "junit" = Just JUnit
readMaybeOutputFormat "json" = Just Json
readMaybeOutputFormat "sarif" = Just Sarif
readMaybeOutputFormat "sonarqube" = Just SonarQube
readMaybeOutputFormat "tty" = Just TTY
readMaybeOutputFormat _ = Nothing


-- | Where a report is written to.
data Destination
  = Stdout
  | OutputFile FilePath
  deriving (Eq, Show)

-- | Reads an output destination the way it is given on the command line:
-- @-@ stands for the standard output, everything else is a file name.
readDestination :: FilePath -> Destination
readDestination "-" = Stdout
readDestination path = OutputFile path


-- | What became of one Dockerfile.
data Result s e = Result
  { fileName :: Text.Text,
    outcome :: Outcome s e
  }

-- | A Dockerfile either does not parse, or it parses and is checked: there
-- is a parse error or there are findings, never both.
data Outcome s e
  = ParseFailed (ParseErrorBundle s e)
  | Linted SortedFindings

toResult :: Text.Text -> Either (ParseErrorBundle s e) Findings -> Result s e
toResult file res =
  case res of
    Left err -> Result file (ParseFailed err)
    Right c -> Result file (Linted (sortByLine c))

-- | The parse error of a result as a sequence, for the formatters that render
-- parse errors and findings into one flat list.
errors :: Result s e -> Seq (ParseErrorBundle s e)
errors Result {outcome = ParseFailed err} = Seq.singleton err
errors Result {outcome = Linted _} = Seq.empty

-- | The findings of a result in line order; none if the Dockerfile did not
-- parse.
checks :: Result s e -> Findings
checks Result {outcome = ParseFailed _} = Seq.empty
checks Result {outcome = Linted c} = inLineOrder c

severityText :: Severity -> Text.Text
severityText s =
  case s of
    SevError -> "error"
    SevWarning -> "warning"
    SevInfo -> "info"
    SevStyle -> "style"

stripNewlines :: String -> String
stripNewlines =
  map
    ( \c ->
        if c == '\n'
          then ' '
          else c
    )

errorMessageLine :: (VisualStream s, TraversableStream s, ShowErrorComponent e) => ParseErrorBundle s e -> String
errorMessageLine err@(ParseErrorBundle e _) =
  errorPositionPretty err ++ " " ++ parseErrorTextPretty (NE.head e)

errorMessage :: (VisualStream s, ShowErrorComponent e) => ParseErrorBundle s e -> String
errorMessage (ParseErrorBundle e _) =
  reverse . dropWhile (== '\n') . reverse $ parseErrorTextPretty (NE.head e)

errorPositionPretty :: TraversableStream s => ParseErrorBundle s e -> String
errorPositionPretty err = sourcePosPretty (errorPosition err)

errorPosition :: TraversableStream s => ParseErrorBundle s e -> Text.Megaparsec.Pos.SourcePos
errorPosition (ParseErrorBundle e s) =
  let (_, posState) = reachOffset (errorOffset (NE.head e)) s
   in pstateSourcePos posState
