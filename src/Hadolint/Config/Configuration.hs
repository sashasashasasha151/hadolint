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

-- Configurations are always built with named fields, never positionally:
-- several fields share a type, so a positional mix-up would still compile.
-- The library is built with -Werror=missing-fields, so a field cannot be
-- forgotten either.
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

-- | Scalar settings from the partial configuration override the base;
-- list-like settings are appended to it.
applyPartialConfiguration ::
  Configuration -> PartialConfiguration -> Configuration
applyPartialConfiguration config partial =
  Configuration
    { noFail = override noFail partialNoFail,
      noColor = override noColor partialNoColor,
      verbose = override verbose partialVerbose,
      formats = append formats partialFormats,
      errorRules = append errorRules partialErrorRules,
      warningRules = append warningRules partialWarningRules,
      infoRules = append infoRules partialInfoRules,
      styleRules = append styleRules partialStyleRules,
      ignoreRules = append ignoreRules partialIgnoreRules,
      allowedRegistries = append allowedRegistries partialAllowedRegistries,
      labelSchema = append labelSchema partialLabelSchema,
      strictLabels = override strictLabels partialStrictLabels,
      disableIgnorePragma = override disableIgnorePragma partialDisableIgnorePragma,
      failureThreshold = override failureThreshold partialFailureThreshold
    }
  where
    override :: (Configuration -> a) -> (PartialConfiguration -> Maybe a) -> a
    override field pfield = fromMaybe (field config) (pfield partial)

    append :: Semigroup a => (Configuration -> a) -> (PartialConfiguration -> a) -> a
    append field pfield = field config <> pfield partial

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


-- | Combines two partial configurations; the right one is the later, more
-- specific source. Scalar settings are taken from the right one when it sets
-- them, list-like settings are concatenated.
instance Semigroup PartialConfiguration where
  a <> b =
    PartialConfiguration
      { partialNoFail = later partialNoFail,
        partialNoColor = later partialNoColor,
        partialVerbose = later partialVerbose,
        partialFormats = both partialFormats,
        partialErrorRules = both partialErrorRules,
        partialWarningRules = both partialWarningRules,
        partialInfoRules = both partialInfoRules,
        partialStyleRules = both partialStyleRules,
        partialIgnoreRules = both partialIgnoreRules,
        partialAllowedRegistries = both partialAllowedRegistries,
        partialLabelSchema = both partialLabelSchema,
        partialStrictLabels = later partialStrictLabels,
        partialDisableIgnorePragma = later partialDisableIgnorePragma,
        partialFailureThreshold = later partialFailureThreshold
      }
    where
      later :: (PartialConfiguration -> Maybe x) -> Maybe x
      later field = field b <|> field a

      both :: Semigroup x => (PartialConfiguration -> x) -> x
      both field = field a <> field b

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
