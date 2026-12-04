# Measured read workloads

Gas of the isolated outer call, including warm-up where requested.
A negative saved delta means a regression. No full-hook or production savings are implied.

## Optimizer runs 200

| Start workload | Current | Contiguous4 | Sparse3 | Selected3calls |
|---|---:|---:|---:|---:|
| cold | 39,472 | 38,325 | 37,108 | 36,576 |
| slot0warm | 40,174 | 38,966 | 37,750 | 37,278 |
| allwarm | 41,478 | 40,331 | 41,117 | 40,540 |
| ten | 87,463 | 75,906 | 81,621 | 76,453 |

| Inside workload | Current | Shared | Batched |
|---|---:|---:|---:|
| one | 47,845 | 48,294 | 48,201 |
| four | 98,434 | 92,240 | 89,639 |
| 24unique | 428,201 | 376,429 | 357,002 |
| 24adjacent | 345,147 | 293,922 | 274,495 |
| 24warm | 511,555 | 459,261 | 439,140 |

| Isolated reader contract | Runtime bytes |
|---|---:|
| CurrentStartReader | 2,050 |
| ContiguousStartReader | 1,842 |
| SparseStartReader | 2,003 |
| SelectedStartReader | 2,034 |
| CurrentInsideReader | 1,967 |
| SharedInsideReader | 2,074 |
| BatchedInsideReader | 1,946 |
| SeededState | 748 |

## Optimizer runs 44444444

| Start workload | Current | Contiguous4 | Sparse3 | Selected3calls |
|---|---:|---:|---:|---:|
| cold | 39,250 | 38,123 | 36,910 | 36,357 |
| slot0warm | 39,925 | 38,737 | 37,525 | 37,032 |
| allwarm | 41,214 | 40,087 | 40,877 | 40,279 |
| ten | 85,918 | 74,588 | 80,343 | 74,938 |

| Inside workload | Current | Shared | Batched |
|---|---:|---:|---:|
| one | 47,707 | 48,150 | 48,099 |
| four | 97,945 | 91,844 | 89,411 |
| 24unique | 425,372 | 374,353 | 355,934 |
| 24adjacent | 342,318 | 291,846 | 273,427 |
| 24warm | 508,021 | 456,480 | 437,373 |

| Isolated reader contract | Runtime bytes |
|---|---:|
| CurrentStartReader | 2,583 |
| ContiguousStartReader | 2,305 |
| SparseStartReader | 2,500 |
| SelectedStartReader | 2,567 |
| CurrentInsideReader | 2,388 |
| SharedInsideReader | 2,493 |
| BatchedInsideReader | 2,333 |
| SeededState | 1,023 |

