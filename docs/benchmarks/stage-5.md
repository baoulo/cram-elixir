# Stage 5 benchmark

Status: measured. This is one run on one synthetic file. It is not a comparison with samtools and it is not a conformance result.

## Setup printed by `mix run bench/run.exs`

```
fixture: test/fixtures/decode/no_ref.cram
fixture_bytes: 1116
record_count: 2
elixir: 1.20.2
otp: 28
architecture: aarch64-apple-darwin25.2.0
schedulers: 10
wordsize: 8
rustc: rustc 1.97.1 (8bab26f4f 2026-07-14)
noodles-cram: 0.103.0
samtools: samtools 1.25; Using htslib 1.25
one_read_total_memory_delta_bytes: 39744
```

Benchee also printed: Operating System macOS, CPU Apple M1 Max, 10 cores, 64 GB, Erlang 28.3.1, JIT enabled. Warmup 200 ms, time 1 s, memory time 1 s, parallel 1.

The one-read figure is a single `:erlang.memory(:total)` delta around one `CRAM.read/2`. It is not the Benchee memory statistic.

## Numbers Benchee printed

```
Name           ips        average  deviation         median         99th %
read        1.13 K        0.89 ms    ±38.12%        0.85 ms        2.06 ms
info        0.51 K        1.95 ms   ±328.05%        1.06 ms       23.83 ms

Comparison:
read        1.13 K
info        0.51 K - 2.20x slower +1.06 ms

Name    Memory usage
read        25.85 KB
info        92.54 KB - 3.58x memory usage +66.69 KB

**All measurements for memory usage were the same**
```

`info` opens the file and walks every container. `read` opens the file and decodes two reference-free records. The `info` average is pulled by a 99th percentile of 23.83 ms; the median is 1.06 ms. Both jobs include open and close.

## Not measured

No samtools timing. No large file. No region-query timing. GitHub Actions was not used for this run.
