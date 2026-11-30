module Hadolint.Rule.DL3026 (rule) where

import qualified Data.Maybe as Maybe
import qualified Data.Set as Set
import Data.String ( IsString(..) )
import Data.Text (Text, pack, unpack, drop, dropEnd, isSuffixOf, isPrefixOf)
import Hadolint.Rule
import Language.Docker.Syntax

rule :: Set.Set Registry -> Rule args
rule allowed = customRule check (emptyState Set.empty)
  where
    code = "DL3026"
    severity = DLErrorC
    message = "Use only an allowed registry in the FROM image"

    check line st (From BaseImage {image, alias}) =
      let newState = st |> modify (maybe id Set.insert alias)
       in if doCheck (state st) image
            then newState
            else newState |> addFail CheckFailure {..}
    check line st (Copy _ (CopyFlags _ _ _ _ (CopySource src) _)) =
      let img = fromString ( Data.Text.unpack src )
       in if doCheck (state st) img
            then st
            else st |> addFail CheckFailure {..}
    check line st (Run (RunArgs _ (RunFlags m _ _))) =
       if null $ Set.filter (not . checkMount st) m
         then st
         else st |> addFail CheckFailure {..}
    check _ st _ = st

    checkMount st (CacheMount (CacheOpts _ _ _ _ fi _ _ _ _)) =
      let img = fromString $ unpack $ Maybe.fromMaybe "scratch" fi
       in doCheck (state st) img
    checkMount st (BindMount (BindOpts _ _ fi _ _)) =
      let img = fromString $ unpack $ Maybe.fromMaybe "scratch" fi
       in doCheck (state st) img
    checkMount _ _ = True

    doCheck st img = Set.member (toImageAlias img) st || Set.null allowed || isAllowed img

    toImageAlias = ImageAlias . imageName
    isAllowed Image {registryName = Just registry} = isRegistryAllowed registry
    isAllowed Image {registryName = Nothing, imageName} =
      imageName == "scratch"
        || isRegistryAllowed "docker.io"
        || isRegistryAllowed "hub.docker.com"

    isRegistryAllowed registry = any (`matchRegistry` registry) allowedPatterns
    allowedPatterns = map toPattern (Set.toList allowed)
{-# INLINEABLE rule #-}

-- | What a `--trusted-registry` value means. The value is written like a
-- registry name but may carry one wildcard.
data RegistryPattern
  = -- | @*@
    AnyRegistry
  | -- | @*suffix@
    RegistryEndingWith Text
  | -- | @prefix*@
    RegistryStartingWith Text
  | -- | no wildcard
    ExactRegistry Text

toPattern :: Registry -> RegistryPattern
toPattern (Registry allow)
  | allow == star = AnyRegistry
  | star `isPrefixOf` allow = RegistryEndingWith (Data.Text.drop 1 allow)
  | star `isSuffixOf` allow = RegistryStartingWith (Data.Text.dropEnd 1 allow)
  | otherwise = ExactRegistry allow
  where
      star = pack "*"

matchRegistry :: RegistryPattern -> Registry -> Bool
matchRegistry allow (Registry registry) =
  case allow of
    AnyRegistry -> True
    RegistryEndingWith suffix -> suffix `isSuffixOf` registry
    RegistryStartingWith prefix -> prefix `isPrefixOf` registry
    ExactRegistry name -> registry == name
