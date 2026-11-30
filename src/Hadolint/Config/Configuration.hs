module Hadolint.Config.Configuration
  ( Configuration (..),
    PartialConfiguration (..),

    applyPartialConfiguration,
  )
where

import Data.Maybe (fromMaybe)
import Control.Applicative
import Data.Coerce (coerce)
import Data.Default
import Data.Text (Text)
import Data.YAML ((.:?), (.!=))
import GHC.Generics (Generic)
import Hadolint.Formatter.Format (OutputFormat (..))
import Hadolint.Rule (RuleCode (..), DLSeverity (..), LabelSchema)
import Language.Docker
import Prettyprinter
import qualified Data.Map as Map
import qualified Data.Set as Set
import qualified Data.YAML as Yaml


data Configuration =
  Configuration
    { noFail :: Bool,
      noColor :: Bool,
      verbose :: Bool,
      formats :: [OutputFormat],
      errorRules :: [RuleCode],
      warningRules :: [RuleCode],
      infoRules :: [RuleCode],
      styleRules :: [RuleCode],
      ignoreRules :: [RuleCode],
      allowedRegistries :: Set.Set Registry,
      labelSchema :: LabelSchema,
      strictLabels :: Bool,
      disableIgnorePragma :: Bool,
      failureThreshold :: DLSeverity
    }
  deriving (Eq, Show)

-- Note: the instances and functions below construct the records with named
-- fields rather than positionally. Several fields share a type (five 'Bool's,
-- five '[RuleCode]'s), so a positional mix-up would still type-check; with
-- named fields (and 'StrictData', which turns a missing field into an error)
-- the compiler checks that every field is set, and set from the right source.
instance Default Configuration where
  def =
    Configuration
      { noFail = False,
        noColor = False,
        verbose = False,
        formats = mempty,
        errorRules = mempty,
        warningRules = mempty,
        infoRules = mempty,
        styleRules = mempty,
        ignoreRules = mempty,
        allowedRegistries = mempty,
        labelSchema = mempty,
        strictLabels = False,
        disableIgnorePragma = False,
        failureThreshold = def
      }

applyPartialConfiguration ::
  Configuration -> PartialConfiguration -> Configuration
applyPartialConfiguration config partial =
  Configuration
    { noFail = fromMaybe (noFail config) (partialNoFail partial),
      noColor = fromMaybe (noColor config) (partialNoColor partial),
      verbose = fromMaybe (verbose config) (partialVerbose partial),
      formats = formats config <> partialFormats partial,
      errorRules = errorRules config <> partialErrorRules partial,
      warningRules = warningRules config <> partialWarningRules partial,
      infoRules = infoRules config <> partialInfoRules partial,
      styleRules = styleRules config <> partialStyleRules partial,
      ignoreRules = ignoreRules config <> partialIgnoreRules partial,
      allowedRegistries = allowedRegistries config <> partialAllowedRegistries partial,
      labelSchema = labelSchema config <> partialLabelSchema partial,
      strictLabels = fromMaybe (strictLabels config) (partialStrictLabels partial),
      disableIgnorePragma =
        fromMaybe (disableIgnorePragma config) (partialDisableIgnorePragma partial),
      failureThreshold =
        fromMaybe (failureThreshold config) (partialFailureThreshold partial)
    }

instance Pretty Configuration where
  pretty c =
    nest 2
      ( vsep
          [ "Configuration:",
            "no fail:" <+> pretty (noFail c),
            "no color:" <+> pretty (noColor c),
            nest 2 ( "output format:\n" <> prettyPrintList pretty (formats c) ),
            "failure threshold:" <+> pretty (failureThreshold c),
            prettyPrintRulelist "error" (errorRules c),
            prettyPrintRulelist "warning" (warningRules c),
            prettyPrintRulelist "info" (infoRules c),
            prettyPrintRulelist "style" (styleRules c),
            prettyPrintRulelist "ignore" (ignoreRules c),
            "strict labels:" <+> pretty (strictLabels c),
            prettyPrintLabelSchema (labelSchema c),
            "disable ignore pragma:" <+> pretty (disableIgnorePragma c),
            prettyPrintRegistries (allowedRegistries c)
          ]
      )

prettyPrintRulelist :: String -> [RuleCode] -> Doc ann
prettyPrintRulelist name lst =
  nest 2 (("override" <+> pretty name <> ":\n") <> prettyPrintList pretty lst)

-- | This function needs to convert the set to a list because Doc ann is not
-- ordered.
prettyPrintRegistries :: Set.Set Registry -> Doc ann
prettyPrintRegistries regs =
  nest 2 ( "allowed registries:\n"
             <> prettyPrintList
                 (\r -> "-" <+> pretty (unRegistry r))
                 (Set.toList regs)
         )

prettyPrintLabelSchema :: LabelSchema -> Doc ann
prettyPrintLabelSchema ls =
  nest 2 ( "label schema:\n"
             <> prettyPrintList
                  (\(n, t) -> pretty n <> ":" <+> pretty t)
                  (Map.toList ls)
         )

-- | pretty print a list with a custom pretty printing function for each element
prettyPrintList :: (a -> Doc ann) -> [a] -> Doc ann
prettyPrintList _ [] = "none"
prettyPrintList prnt lst = vsep (fmap (\i -> "-" <+> prnt i) lst)


data PartialConfiguration =
  PartialConfiguration
    { partialNoFail :: Maybe Bool,
      partialNoColor :: Maybe Bool,
      partialVerbose :: Maybe Bool,
      partialFormats :: [OutputFormat],
      partialErrorRules :: [RuleCode],
      partialWarningRules :: [RuleCode],
      partialInfoRules :: [RuleCode],
      partialStyleRules :: [RuleCode],
      partialIgnoreRules :: [RuleCode],
      partialAllowedRegistries :: Set.Set Registry,
      partialLabelSchema :: LabelSchema,
      partialStrictLabels :: Maybe Bool,
      partialDisableIgnorePragma :: Maybe Bool,
      partialFailureThreshold :: Maybe DLSeverity
    }
  deriving (Eq, Show)


-- | Combining two partial configurations: settings with a single value are
-- right-biased (the right-hand side wins when it is set), list-like settings
-- are concatenated.
instance Semigroup PartialConfiguration where
  a <> b =
    PartialConfiguration
      { partialNoFail = partialNoFail b <|> partialNoFail a,
        partialNoColor = partialNoColor b <|> partialNoColor a,
        partialVerbose = partialVerbose b <|> partialVerbose a,
        partialFormats = partialFormats a <> partialFormats b,
        partialErrorRules = partialErrorRules a <> partialErrorRules b,
        partialWarningRules = partialWarningRules a <> partialWarningRules b,
        partialInfoRules = partialInfoRules a <> partialInfoRules b,
        partialStyleRules = partialStyleRules a <> partialStyleRules b,
        partialIgnoreRules = partialIgnoreRules a <> partialIgnoreRules b,
        partialAllowedRegistries =
          partialAllowedRegistries a <> partialAllowedRegistries b,
        partialLabelSchema = partialLabelSchema a <> partialLabelSchema b,
        partialStrictLabels = partialStrictLabels b <|> partialStrictLabels a,
        partialDisableIgnorePragma =
          partialDisableIgnorePragma b <|> partialDisableIgnorePragma a,
        partialFailureThreshold =
          partialFailureThreshold b <|> partialFailureThreshold a
      }

instance Monoid PartialConfiguration where
  mempty =
    PartialConfiguration
      { partialNoFail = Nothing,
        partialNoColor = Nothing,
        partialVerbose = Nothing,
        partialFormats = mempty,
        partialErrorRules = mempty,
        partialWarningRules = mempty,
        partialInfoRules = mempty,
        partialStyleRules = mempty,
        partialIgnoreRules = mempty,
        partialAllowedRegistries = mempty,
        partialLabelSchema = mempty,
        partialStrictLabels = Nothing,
        partialDisableIgnorePragma = Nothing,
        partialFailureThreshold = Nothing
      }

instance Default PartialConfiguration where
  def = mempty

instance Yaml.FromYAML PartialConfiguration where
  parseYAML = Yaml.withMap "Configuration" $ \m -> do
    partialNoFail <- m .:? "no-fail" .!= Nothing
    partialNoColor <- m .:? "no-color" .!= Nothing
    partialVerbose <- m .:? "verbose" .!= Nothing
    partialFmt <- m .:? "format" .!= Nothing
    partialFmts <- m .:? "formats" .!= mempty
    let partialFormats = partialFmts <> listFromMaybe partialFmt
    override <- m .:? "override" .!= mempty
    ignored <- m .:? "ignored" .!= mempty
    trusted <- m .:? "trustedRegistries" .!= mempty
    partialLabelSchema <- m .:? "label-schema" .!= mempty
    partialStrictLabels <- m .:? "strict-labels" .!= Nothing
    partialDisableIgnorePragma <- m .:? "disable-ignore-pragma" .!= Nothing
    let partialIgnoreRules = coerce (ignored :: [Text])
        partialErrorRules = overrideErrorRules override
        partialWarningRules = overrideWarningRules override
        partialInfoRules = overrideInfoRules override
        partialStyleRules = overrideStyleRules override
        partialAllowedRegistries = Set.fromList (coerce (trusted :: [Text]))
    partialFailureThreshold <- m .:? "failure-threshold"
    return PartialConfiguration {..}

listFromMaybe :: Maybe a -> [a]
listFromMaybe Nothing = []
listFromMaybe (Just a) = [a]


data OverrideConfig = OverrideConfig
  { overrideErrorRules :: [RuleCode],
    overrideWarningRules :: [RuleCode],
    overrideInfoRules :: [RuleCode],
    overrideStyleRules :: [RuleCode]
  }
  deriving (Show, Eq, Generic)

instance Semigroup OverrideConfig where
  a <> b =
    OverrideConfig
      { overrideErrorRules = overrideErrorRules a <> overrideErrorRules b,
        overrideWarningRules = overrideWarningRules a <> overrideWarningRules b,
        overrideInfoRules = overrideInfoRules a <> overrideInfoRules b,
        overrideStyleRules = overrideStyleRules a <> overrideStyleRules b
      }

instance Monoid OverrideConfig where
  mempty =
    OverrideConfig
      { overrideErrorRules = mempty,
        overrideWarningRules = mempty,
        overrideInfoRules = mempty,
        overrideStyleRules = mempty
      }

instance Yaml.FromYAML OverrideConfig where
  parseYAML = Yaml.withMap "OverrideConfig" $ \m -> do
    err <- m .:? "error" .!= mempty
    wrn <- m .:? "warning" .!= mempty
    inf <- m .:? "info" .!= mempty
    sty <- m .:? "style" .!= mempty
    let overrideErrorRules = coerce (err :: [Text])
        overrideWarningRules = coerce (wrn :: [Text])
        overrideInfoRules = coerce (inf :: [Text])
        overrideStyleRules = coerce (sty:: [Text])
    return OverrideConfig {..}
