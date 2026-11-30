{-# LANGUAGE ApplicativeDo #-}

module Hadolint.Config.Commandline
  ( CommandlineConfig (..),
    parseCommandline
  )
where

import Control.Applicative
import qualified Data.Map as Map
import qualified Data.Set as Set
import Data.String (IsString (fromString))
import Data.Text (pack)
import Hadolint.Formatter.Format (readMaybeOutputFormat)
import Hadolint.Config.Configuration
import Hadolint.Rule
  ( LabelName,
    LabelType,
    readEitherLabelSchemaEntry,
    readEitherSeverity
  )
import Options.Applicative
  ( FlagFields,
    Mod,
    Parser,
    ReadM,
    action,
    argument,
    completeWith,
    eitherReader,
    flag',
    help,
    long,
    maybeReader,
    metavar,
    option,
    short,
    str,
    strOption,
    switch,
  )


data CommandlineConfig =
  CommandlineConfig
    { showVersion :: Bool,
      configFile :: Maybe FilePath,
      dockerfiles :: [String],
      filePathInReportOption :: Maybe FilePath,
      output :: [FilePath],
      configuration :: PartialConfiguration
    }
  deriving (Eq, Show)

parseCommandline :: Parser CommandlineConfig
parseCommandline =
  CommandlineConfig
    <$> parseVersion
    <*> parseConfigFile
    <*> parseFiles
    <*> parseFilePathInReportOption
    <*> parseOutput
    <*> parseConfiguration
  where
    parseVersion = switch (long "version" <> short 'v' <> help "Show version")

    parseConfigFile =
      optional
        ( strOption
            ( long "config" <> short 'c' <> metavar "FILENAME"
                <> help "Path to the configuration file"
            )
        )

    parseFiles = many (argument str (metavar "DOCKERFILE..." <> action "file"))

    parseFilePathInReportOption =
      optional
        ( strOption
            ( long "file-path-in-report"
                <> metavar "FILEPATHINREPORT"
                <> help "The file path referenced in the generated report.\
                        \ This only applies for the 'checkstyle', 'codeclimate',\
                        \ 'sonarqube', 'junit' and 'gitlab_codeclimate' formats \
                        \ and is useful when running Hadolint with Docker to set \
                        \ the correct file path."
            )
        )

    parseOutput =
      many
        ( strOption
            ( short 'o'
                <> long "output"
                <> metavar "OUTPUT"
                <> help "Output destination file"
            )
        )

    -- Each parser is bound to the name of the field it fills; the record is
    -- then built from those names, so two parsers of the same type cannot end
    -- up in each other's field. The order of the statements is the order of
    -- the options in the help text.
    parseConfiguration = do
      partialNoFail <- parseNoFail
      partialNoColor <- parseNoColor
      partialVerbose <- parseVerbose
      partialFormats <- parseOutputFormat
      partialErrorRules <- parseErrorList
      partialWarningRules <- parseWarningList
      partialInfoRules <- parseInfoList
      partialStyleRules <- parseStyleList
      partialIgnoreRules <- parseIgnoreList
      partialAllowedRegistries <- parseAllowedRegistries
      partialLabelSchema <- parseLabelSchema
      partialStrictLabels <- parseStrictlabels
      partialDisableIgnorePragma <- parseDisableIgnorePragma
      partialFailureThreshold <- parseFailureThreshold
      pure PartialConfiguration {..}

    parseNoFail =
      settingFlag
        ( long "no-fail"
            <> help "Don't exit with a failure status code when any rule is\
                    \ violated"
        )

    parseNoColor =
      settingFlag
        ( long "no-color"
          <> help "Don't colorize output"
        )

    parseVerbose =
      settingFlag
        ( long "verbose"
            <> short 'V'
            <> help "Enables verbose logging of hadolint's output to stderr"
        )

    parseOutputFormat =
      many $
        option
          ( maybeReader (readMaybeOutputFormat . pack) )
          ( long "format"
              <> short 'f' -- options for the output format
              <> help
                "The output format for the results [tty | json | checkstyle |\
                \ codeclimate | gitlab_codeclimate | gnu | codacy | sonarqube |\
                \ sarif | junit] (default: tty)"
              <> completeWith
                  [ "tty",
                    "json",
                    "checkstyle",
                    "codeclimate",
                    "gitlab_codeclimate",
                    "codacy",
                    "sonarqube",
                    "sarif",
                    "junit"
                  ]
          )

    parseErrorList =
      many
        ( strOption
            ( long "error"
                <> help "Make the rule `RULECODE` have the level `error`"
                <> metavar "RULECODE"
            )
        )

    parseWarningList =
      many
        ( strOption
            ( long "warning"
                <> help "Make the rule `RULECODE` have the level `warning`"
                <> metavar "RULECODE"
            )
        )

    parseInfoList =
      many
        ( strOption
            ( long "info"
                <> help "Make the rule `RULECODE` have the level `info`"
                <> metavar "RULECODE"
            )
        )

    parseStyleList =
      many
        ( strOption
            ( long "style"
                <> help "Make the rule `RULECODE` have the level `style`"
                <> metavar "RULECODE"
            )
        )

    parseIgnoreList =
      many
        ( strOption
            ( long "ignore"
                <> metavar "RULECODE"
                <> help "A rule to ignore. If present, the ignore list in the\
                        \ config file is ignored"
            )
        )

    parseAllowedRegistries =
      Set.fromList . fmap fromString
        <$> many
          ( strOption
              ( long "trusted-registry"
                  <> metavar "REGISTRY (e.g. docker.io)"
                  <> help "A docker registry to allow to appear in FROM \
                          \instructions"
              )
          )

    parseLabelSchema =
      Map.fromList
        <$> many
          ( option
              readSingleLabelSchema
              ( long "require-label"
                  <> metavar "LABELSCHEMA (e.g. maintainer:text)"
                  <> help "The option --require-label=label:format makes\
                          \ Hadolint check that the label `label` conforms to\
                          \ format requirement `format`"
              )
          )

    parseStrictlabels =
      settingFlag
        ( long "strict-labels"
            <> help "Do not permit labels other than specified in\
                    \ `label-schema`"
        )

    parseDisableIgnorePragma =
      settingFlag
        ( long "disable-ignore-pragma"
            <> help "Disable inline ignore pragmas \
                    \ `# hadolint ignore=DLxxxx`"
        )

    parseFailureThreshold =
      optional $
        option
          ( eitherReader (readEitherSeverity . pack) )
          ( short 't'
              <> long "failure-threshold"
              <> help
                "Exit with failure code only when rules with a severity equal\
                \ to or above THRESHOLD are violated. Accepted values: [error\
                \ | warning | info | style | ignore | none] (default: info)"
              <> metavar "THRESHOLD"
              <> completeWith
                  [ "error",
                    "warning",
                    "info",
                    "style",
                    "ignore",
                    "none"
                  ]
          )


-- | A flag that switches a boolean setting on.
--
-- The result is 'Just True' if the flag is given and 'Nothing' if it is not;
-- it is never 'Just False'. An absent flag must not look like a decision,
-- because the setting may still come from the environment or the config file,
-- which have lower precedence. All boolean settings have to be parsed with
-- this function, not with 'Options.Applicative.switch'.
settingFlag :: Mod FlagFields Bool -> Parser (Maybe Bool)
settingFlag = optional . flag' True


type SingleLabelSchema = (LabelName, LabelType)

readSingleLabelSchema :: ReadM SingleLabelSchema
readSingleLabelSchema = eitherReader $ \s -> readEitherLabelSchemaEntry (pack s)
