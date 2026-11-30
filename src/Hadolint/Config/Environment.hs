module Hadolint.Config.Environment
  ( getConfigFromEnvironment
  )
where

import Data.Char (toLower)
import Data.Coerce (coerce)
import Data.Map (empty, fromList)
import Data.Set (Set, empty, fromList)
import Data.Text (Text, pack, unpack, drop, splitOn, breakOn)
import Hadolint.Formatter.Format (OutputFormat (..), readMaybeOutputFormat)
import Hadolint.Config.Configuration
import Hadolint.Rule
import Language.Docker.Syntax
import System.Environment


getConfigFromEnvironment :: IO PartialConfiguration
getConfigFromEnvironment = do
  noFail <- maybeTruthy "HADOLINT_NOFAIL"
  noColor <- isSet "NO_COLOR"
  verbose <- maybeTruthy "HADOLINT_VERBOSE"
  formats <- getFormat
  errorRules <- getOverrideList "HADOLINT_OVERRIDE_ERROR"
  warningRules <- getOverrideList "HADOLINT_OVERRIDE_WARNING"
  infoRules <- getOverrideList "HADOLINT_OVERRIDE_INFO"
  styleRules <- getOverrideList "HADOLINT_OVERRIDE_STYLE"
  ignoreRules <- getOverrideList "HADOLINT_IGNORE"
  allowedRegistries <- getAllowedSet "HADOLINT_TRUSTED_REGISTRIES"
  labelSchema <- getLabelSchema "HADOLINT_REQUIRE_LABELS"
  strictLabels <- maybeTruthy "HADOLINT_STRICT_LABELS"
  disableIgnorePragma <- maybeTruthy "HADOLINT_DISABLE_IGNORE_PRAGMA"
  failureThreshold <- getFailureThreshold
  pure
    PartialConfiguration
      { partialNoFail = noFail,
        partialNoColor = noColor,
        partialVerbose = verbose,
        partialFormats = formats,
        partialErrorRules = errorRules,
        partialWarningRules = warningRules,
        partialInfoRules = infoRules,
        partialStyleRules = styleRules,
        partialIgnoreRules = ignoreRules,
        partialAllowedRegistries = allowedRegistries,
        partialLabelSchema = labelSchema,
        partialStrictLabels = strictLabels,
        partialDisableIgnorePragma = disableIgnorePragma,
        partialFailureThreshold = failureThreshold
      }


isSet :: String -> IO (Maybe Bool)
isSet name = do
  e <- lookupEnv name
  case e of
    Just _ -> return $ Just True
    Nothing -> return Nothing

maybeTruthy :: String -> IO (Maybe Bool)
maybeTruthy name = do
  e <- lookupEnv name
  case e of
    Just v ->
      if truthy v
      then return $ Just True
      else return $ Just False
    Nothing -> return Nothing

truthy :: String -> Bool
truthy s = map toLower s `elem` ["1", "y", "on", "true", "yes"]

getFormat :: IO [OutputFormat]
getFormat = do
  maybeString <- lookupEnv "HADOLINT_FORMAT"
  case maybeString of
    Nothing -> return []
    Just s -> return $ flt $ map readMaybeOutputFormat $ splitOn "," (pack s)

  where
    flt :: [Maybe a] -> [a]
    flt [] = []
    flt (Nothing:xs) = flt xs
    flt ((Just x):xs) = x:flt xs

getOverrideList :: String -> IO [RuleCode]
getOverrideList env = do
  maybeString <- lookupEnv env
  case maybeString of
    Just s -> return $ getRulecodes (pack s)
    Nothing -> return []

getRulecodes :: Text -> [RuleCode]
getRulecodes s = do
  list <- splitOn "," s
  let rules = coerce (list :: Text)
  return rules

getAllowedSet :: String -> IO (Set Registry)
getAllowedSet env = do
  maybeString <- lookupEnv env
  case maybeString of
    Just s -> return $ Data.Set.fromList (getAllowed (pack s))
    Nothing -> return Data.Set.empty

getAllowed :: Text -> [Registry]
getAllowed s = do
  list <- splitOn "," s
  let regs = coerce (list :: Text)
  return regs

getLabelSchema :: String -> IO LabelSchema
getLabelSchema env = do
  maybeString <- lookupEnv env
  case maybeString of
    Just s -> return $ Data.Map.fromList (labelSchemaFromText (pack s))
    Nothing -> return Data.Map.empty

labelSchemaFromText :: Text -> [(LabelName, LabelType)]
labelSchemaFromText txt =
  [ (ln, lt) | Right (ln, lt) <- map convertToLabelSchema (convertToPairs txt) ]

convertToPairs :: Text -> [(Text, Text)]
convertToPairs txt = map (breakOn ":") (splitOn "," txt)

convertToLabelSchema :: (Text, Text) -> Either String (LabelName, LabelType)
convertToLabelSchema (tln, tlt) =
  case (readEitherLabelType . Data.Text.drop 1) tlt of
    Right lt -> Right (coerce tln :: Text, lt)
    Left e -> Left (unpack e)

getFailureThreshold :: IO (Maybe DLSeverity)
getFailureThreshold = do
  ft <- lookupEnv "HADOLINT_FAILURE_THRESHOLD"
  return $ (readMaybeSeverity . pack) =<< ft
