# Notice

Conduit is released under the MIT License (see `LICENSE`).

## Optional third-party engines

The **Advanced (Super)** tab can drive three third-party projects. Their source is **not** included
in this repository: each is cloned separately into `vendor/` (git-ignored) as described in
[`docs/product/SUPER-FORKS.md`](docs/product/SUPER-FORKS.md). Each remains under its own upstream
license; check the upstream repository before redistributing it.

| Project | Upstream |
|---------|----------|
| Hermes agent | [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) |
| Dayflow | [JerryZLiu/Dayflow](https://github.com/JerryZLiu/Dayflow) |
| Cua (computer-use) | [trycua/cua](https://github.com/trycua/cua) |

Conduit itself has no third-party Swift or Python package dependencies.
