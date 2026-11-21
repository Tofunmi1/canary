### canary

Canary is a Uniswap v4 hook for curated liquidity where every strategy has to earn its capital.

Status: scaffolding. The design is fixed in [`docs/SPEC.md`](docs/SPEC.md) (the v4 mechanism spec, items 1 to 8). The research that led to it, the replay lab and the first prototype are under [`research/`](research/). Nothing here is audited.

```
src/            contracts (interfaces, libraries, the hook skeleton)
test/           Foundry tests
docs/           SPEC.md and ARCHITECTURE.md
research/       docs, replay lab (lab/), paper (paper/), prototype (prototype/)
```

Build and test:

```
forge install     # lib/ is tracked as submodules
forge build
forge test
```

New code uses Solidity 0.8.38. Mainnet is the measurement target.
