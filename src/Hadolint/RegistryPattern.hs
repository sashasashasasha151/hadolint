module Hadolint.RegistryPattern
  ( RegistryPattern,
    registryPattern,
    renderRegistryPattern,
    matchesRegistry,
  )
where

import Data.Ord (comparing)
import Data.String (IsString (..))
import Data.Text (Text)
import Language.Docker.Syntax (Registry (..))
import Prettyprinter (Pretty, pretty)
import qualified Data.Text as Text


-- | A trusted registry from the configuration. It is a pattern, not a
-- registry name: @*@ allows every registry, @*suffix@ and @prefix*@ allow
-- the registries ending or starting with the given text, and anything else
-- must match exactly. Build one with 'registryPattern' (or a string
-- literal) and test it with 'matchesRegistry'; the constructors are not
-- exported, so a pattern can not be compared with a 'Registry' by mistake.
data RegistryPattern
  = AnyRegistry
  | RegistrySuffix Text
  | RegistryPrefix Text
  | RegistryExact Text

-- | Reads a pattern. Every text is a valid pattern.
registryPattern :: Text -> RegistryPattern
registryPattern t
  | t == "*" = AnyRegistry
  | Just suffix <- Text.stripPrefix "*" t = RegistrySuffix suffix
  | Just prefix <- Text.stripSuffix "*" t = RegistryPrefix prefix
  | otherwise = RegistryExact t

-- | The text the pattern was read from.
renderRegistryPattern :: RegistryPattern -> Text
renderRegistryPattern AnyRegistry = "*"
renderRegistryPattern (RegistrySuffix suffix) = "*" <> suffix
renderRegistryPattern (RegistryPrefix prefix) = prefix <> "*"
renderRegistryPattern (RegistryExact t) = t

matchesRegistry :: RegistryPattern -> Registry -> Bool
matchesRegistry AnyRegistry _ = True
matchesRegistry (RegistrySuffix suffix) r = suffix `Text.isSuffixOf` unRegistry r
matchesRegistry (RegistryPrefix prefix) r = prefix `Text.isPrefixOf` unRegistry r
matchesRegistry (RegistryExact t) r = t == unRegistry r

-- Equality and order are those of the original text, so that a set of
-- patterns behaves (and prints) like the set of texts it was read from.
instance Eq RegistryPattern where
  a == b = renderRegistryPattern a == renderRegistryPattern b

instance Ord RegistryPattern where
  compare = comparing renderRegistryPattern

instance Show RegistryPattern where
  show = show . renderRegistryPattern

instance IsString RegistryPattern where
  fromString = registryPattern . Text.pack

instance Pretty RegistryPattern where
  pretty = pretty . renderRegistryPattern
