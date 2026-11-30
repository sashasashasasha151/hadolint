module Hadolint.Rule.DL3023 (rule) where

import Hadolint.Rule
import Language.Docker.Syntax

-- | The state is the alias of the current stage: 'Nothing' before the first
-- `FROM` and in a stage without an alias.
rule :: Rule args
rule = customRule check (emptyState (Nothing :: Maybe ImageAlias))
  where
    code = "DL3023"
    severity = DLErrorC
    message = "`COPY --from` cannot reference its own `FROM` alias"

    -- Remember the alias of the stage we are in, if it has one
    check _ st (From BaseImage {alias}) = st |> replaceWith alias
    check line st@(State _ (Just (ImageAlias currentAlias))) (Copy (CopyArgs _ _) (CopyFlags _ _ _ _ (CopySource stageName) _))
      | currentAlias /= stageName = st
      | otherwise = st |> addFail CheckFailure {..}
    -- cannot copy from the same stage!
    check _ st _ = st
{-# INLINEABLE rule #-}
