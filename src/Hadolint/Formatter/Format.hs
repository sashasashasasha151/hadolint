module Hadolint.Formatter.Format
  ( OutputFormat (..),
    OutputDestination (..),
    ColorMode (..),
    Result (..),
    colorModeFromNoColor,
    readOutputDestination,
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
import qualified Hadolint.Rule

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
--
-- On the command line the destination @-@ stands for standard output. That
-- convention is resolved once, by 'readOutputDestination'; from there on
-- standard output is its own case and cannot be opened as a file named @-@.
data OutputDestination
  = StandardOutput
  | OutputFile FilePath
  deriving (Eq, Show)

-- | Reads a destination as given by the user: @-@ is standard output,
-- everything else is the path of the file to write.
readOutputDestination :: String -> OutputDestination
readOutputDestination "-" = StandardOutput
readOutputDestination path = OutputFile path

-- | Whether a formatter may use terminal colors.
--
-- The configuration knows this as the flag @no-color@, whose 'True' means
-- "without colors". A bare 'Bool' travelling to the formatters does not say
-- which way round it is, so the flag is converted once, with
-- 'colorModeFromNoColor', and the formatters receive the answer itself.
data ColorMode
  = Color
  | NoColor
  deriving (Eq, Show)

-- | Interprets the value of the @no-color@ setting.
colorModeFromNoColor :: Bool -> ColorMode
colorModeFromNoColor True = NoColor
colorModeFromNoColor False = Color


data Result s e = Result
  { fileName :: Text.Text,
    errors :: Seq (ParseErrorBundle s e),
    checks :: Hadolint.Rule.Failures
  }

toResult :: Text.Text -> Either (ParseErrorBundle s e) Hadolint.Rule.Failures -> Result s e
toResult file res =
  case res of
    Left err -> Result file (Seq.singleton err) mempty
    Right c -> Result file mempty (Seq.unstableSort c)

severityText :: Hadolint.Rule.DLSeverity -> Text.Text
severityText s =
  case s of
    Hadolint.Rule.DLErrorC -> "error"
    Hadolint.Rule.DLWarningC -> "warning"
    Hadolint.Rule.DLInfoC -> "info"
    Hadolint.Rule.DLStyleC -> "style"
    _ -> ""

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
