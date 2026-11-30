module Hadolint.Rule.DL3061 (rule) where

import Hadolint.Rule
import Language.Docker.Syntax


-- | Where in the Dockerfile the rule is: still in the preamble, where only
-- `ARG`, comments and pragmas may appear, or past the first `FROM`.
data Position = BeforeFirstFrom | AfterFirstFrom

rule :: Rule args
rule = customRule check (emptyState BeforeFirstFrom)
  where
    code = "DL3061"
    severity = DLErrorC
    message = "Invalid instruction order. Dockerfile must begin with `FROM`,\
              \ `ARG` or comment."

    check _ st (From _) = st |> replaceWith AfterFirstFrom
    check _ st (Comment _) = st
    check _ st (Pragma _) = st
    check _ st (Arg _ _) = st
    check _ st@(State _ AfterFirstFrom) _ = st
    check line st@(State _ BeforeFirstFrom) _ = st |> addFail CheckFailure {..}
{-# INLINEABLE rule #-}
