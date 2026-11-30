module Hadolint.Formatter.TTY
  ( hWrite,
    formatCheck,
    formatError
  )
where

import Colourista
import qualified Control.Foldl as Foldl
import qualified Data.Text as Text
import Hadolint.Formatter.Format
import Hadolint.Finding (Finding (..), Severity (..))
import Hadolint.Rule (RuleCode (..))
import Language.Docker.Syntax
import System.IO (Handle, hPutStrLn)
import Text.Megaparsec (TraversableStream)
import Text.Megaparsec.Error
import Text.Megaparsec.Stream (VisualStream)

formatError :: (VisualStream s, TraversableStream s, ShowErrorComponent e) => ParseErrorBundle s e -> String
formatError err = stripNewlines (errorMessageLine err)

formatCheck :: Bool -> Text.Text -> Finding -> Text.Text
formatCheck nocolor source Finding {code, severity, line, message} =
  formatPos source line
    <> unRuleCode code
    <> " "
    <> ( if nocolor
           then severityText severity
           else colorizedSeverity severity
       )
    <> ": "
    <> message

formatPos :: Filename -> Linenumber -> Text.Text
formatPos source line = source <> ":" <> Text.pack (show line) <> " "

hWrite ::
  (VisualStream s, TraversableStream s, ShowErrorComponent e, Foldl.Foldable f) =>
  Handle ->
  f (Result s e) ->
  Bool ->
  IO ()
hWrite handle results color = mapM_ writeResult results
  where
    writeResult result@Result {fileName} =
      writeErrors (errors result) >> writeChecks fileName (checks result)
    writeErrors = mapM_ (hPutStrLn handle . formatError)
    writeChecks fileName = mapM_ (hPutStrLn handle . Text.unpack . formatCheck color fileName)

colorizedSeverity :: Severity -> Text.Text
colorizedSeverity s =
  case s of
    SevError -> formatWith [bold, red] $ severityText s
    SevWarning -> formatWith [bold, yellow] $ severityText s
    SevInfo -> formatWith [green] $ severityText s
    SevStyle -> formatWith [cyan] $ severityText s
