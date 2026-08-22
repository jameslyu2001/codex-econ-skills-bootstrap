---
name: aea-replication-readme
description: Create or audit a replication-package README for an economics paper using the AEA-oriented template as a reference. Use when preparing data and code for journal submission, archive deposit, or independent reproduction.
---

# Replication README

Produce instructions that let a qualified researcher understand the package, obtain permitted inputs, run the analysis, and connect generated artifacts to manuscript exhibits.

## Inspect Before Writing

Inventory the package rather than guessing. Identify data sources and access restrictions, software and package versions, entry points, expected runtime, random seeds, platform assumptions, generated outputs, and any files intentionally excluded.

Trace every manuscript table and figure to its producing command or script. Where execution cannot be tested, label the instruction as unverified and state what evidence is missing.

## README Content

Cover package scope, directory structure, data provenance and access, computational requirements, setup, execution order, expected outputs, runtime and storage, controlled randomness, and a manuscript-to-output crosswalk. Explain confidential or proprietary inputs without exposing them.

Use concrete relative paths and commands found in the package. Do not invent authors, licenses, data citations, checksums, software versions, or successful run claims.

When exact template wording or current journal requirements matter, consult the pinned upstream source recorded in the repository manifest and attribute it. Paraphrase by default; do not copy unlicensed text into the project.

## Audit Mode

When reviewing an existing README, lead with blocking reproducibility gaps, then ambiguous instructions, then editorial improvements. Keep the review read-only unless the user asks for edits.

## Provenance

This is an independently written Codex wrapper that points to `social-science-data-editors/template_README` as an external reference. No upstream template text is bundled here.
