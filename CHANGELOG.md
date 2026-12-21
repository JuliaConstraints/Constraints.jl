# Changelog

## 1.0.0

Use the penalty API for bound and learned functions. Choose implementations
from a scoped library without changing the original satisfaction predicate.

## 0.6.0

**Breaking change.** Replace the error API with `penalty_f`, `bind_penalty`
and the corresponding penalty types. Add independent penalty libraries,
scoped selection and TOML persistence for references and surrogate compositions.

## 0.5.14

Reuse integer frequency storage for incremental AllDifferent evaluation.
Cover single and paired changes, committed moves and rollback, including
collisions between keys.
