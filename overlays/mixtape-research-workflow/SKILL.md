---
name: mixtape-research-workflow
description: Run a reproducible empirical economics workflow from research question through design, code, results, interpretation, and presentation. Use when planning or executing a causal inference project and when checking that claims remain connected to evidence.
---

# Empirical Research Workflow

Treat each substantive claim as the end of an auditable chain: question, estimand, identifying variation, data construction, estimator, output, interpretation.

## Frame The Study

Clarify the population, treatment or exposure, outcome, comparison, time horizon, unit of analysis, and target estimand. Record the identifying assumptions and the empirical patterns that would weaken them.

Before writing analysis code, map required variables to available data and separate raw inputs from derived data. Never modify raw source files in place.

## Build The Evidence Chain

Use deterministic scripts to create cleaned data, estimates, tables, and figures. Generated artifacts should identify the code that produced them. Prefer a numbered or dependency-aware pipeline when the project already uses one.

Run design-appropriate diagnostics and robustness checks. Interpret effect size, uncertainty, sample definition, and external validity together; do not promote a statistical result into a stronger causal claim than the design supports.

When drafting prose or slides, take numeric statements from verified outputs. If manuscript text and generated results disagree, flag the discrepancy and trace it to its source before editing the claim.

## Finish

Verify that the main result can be regenerated, the bibliography resolves, and the final narrative states assumptions and limitations. Report remaining research risks separately from ordinary writing improvements.

## Provenance

This is an independently written Codex wrapper informed by the research-workflow category represented by `scunning1975/MixtapeTools`. It does not reproduce that repository's instructions.
