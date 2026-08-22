---
name: autoresearch-program
description: Run a bounded, metric-driven autonomous research loop in a code project. Use when the user wants Codex to propose, execute, evaluate, and log iterative experiments under an explicit time or compute budget.
---

# Bounded Autoresearch

Turn open-ended experimentation into a controlled sequence of comparable trials.

## Define The Contract

Before changing code, identify the editable surface, files that must remain fixed, evaluation command, primary metric and direction, resource budget, maximum rounds, artifact location, and stopping conditions. Establish a reproducible baseline first.

Do not infer permission for indefinite or unattended execution. If the user has not supplied a limit, choose a small bounded batch and return results before continuing. Respect compute, cost, network, and external-service constraints.

## Experiment Loop

For each round:

1. State one testable hypothesis and the intended code change.
2. Make the smallest change that tests it.
3. Run the same evaluation protocol used for the baseline.
4. Record the change, metric, runtime, errors, and interpretation.
5. Keep the change only when the evidence and project policy justify it; otherwise restore the prior experiment state without discarding unrelated user work.

Avoid tuning against a changing benchmark. Treat failed runs and invalid measurements as information, not improvements. Periodically test whether accumulated changes still reproduce from a clean start.

## Report

Return a ranked experiment table, the current best state, uncertainty or comparability concerns, and the most promising next hypotheses. Never claim an improvement from a missing, incomparable, or selectively reported metric.

## Provenance

This is an independently written Codex wrapper inspired by the experiment-program concept in `karpathy/autoresearch`. The upstream `program.md` is fetched separately at its pinned commit and is not reproduced here.
