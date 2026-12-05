# Public asset boundary

The member root publishes source, tests, examples that are still supported, public contracts, reproducible tools, and user-facing manual content.

Project governance, work-order records, internal evidence, benchmark baselines, and agent receipts belong under the project-set root internal asset directory. They must not be copied into a member commit.

`tools/` is reserved for reproducible developer tooling. `scripts/` is retained only for small build and verification entrypoints. Evidence, benchmark output, generated HTML, caches, and other non-code residue belong in the internal asset area or `manual/` when the material is intentionally public.

The current migration review covers `bench/`, `contracts/`, `proofs/`, `examples/`, `images/`, `scripts/`, and `tools/`. The review must classify each file before moving it because some contracts and fixtures are consumed by the public CLI.
