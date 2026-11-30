module Hadolint.Rule.DL3012 (rule) where

import Hadolint.Rule
import Language.Docker.Syntax


-- | Whether the current stage already has a `HEALTHCHECK`.
data HasHealthcheck = HasHealthcheck | NoHealthcheck

rule :: Rule args
rule = customRule check (emptyState NoHealthcheck)
  where
    code = "DL3012"
    severity = DLErrorC
    message = "Multiple `HEALTHCHECK` instructions"
    check _ st From {} = st |> replaceWith NoHealthcheck
    check _ st@(State _ NoHealthcheck) Healthcheck {} = st |> replaceWith HasHealthcheck
    check line st@(State _ HasHealthcheck) Healthcheck {} = st |> addFail CheckFailure {..}
    check _ st _ = st
{-# INLINEABLE rule #-}
