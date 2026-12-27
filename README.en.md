# RouteCheck

China return-route check. One command shows which backbone a VPS uses back to China Telecom, China Unicom and China Mobile: premium or ordinary.

[中文](README.md)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/RouteCheck/main/check.sh)
```

## How it works

Probes three backbone targets per carrier (Shanghai/Beijing/Guangzhou, nine paths in parallel, ~10 seconds) and classifies the hops:

| Hop segment | Verdict |
| --- | --- |
| 59.43.*, no 202.97 anywhere | China Telecom CN2 GIA |
| 59.43.*, then 202.97 domestically | China Telecom CN2 GT |
| 218.105.* / 210.51.* | China Unicom 9929 |
| 223.120.* | China Mobile CMIN2 |
| 202.97.* | China Telecom 163 |
| 219.158.* | China Unicom 4837 |
| 223.118.* / 223.119.* without 223.120 | China Mobile CMI |

The best of the three cities wins per carrier (premium first, then latency); all cities are shown. Borrowed routes are reported as-is: if Telecom traffic returns via Unicom 9929, it says 9929.

Rules were calibrated on three real machines (optimized Los Angeles, Malaysia Premium, ordinary Vienna) against the providers' stated routes.

## Return route only

The return route (VPS -> China) is what optimized-line products sell, and it can be measured from the VPS. The forward route needs probes inside China; this script does not measure or guess it.

Results are as measured now. Providers can reroute anytime.

## Usage

```bash
bash check.sh              # test all three carriers
bash check.sh -v           # show every hop
bash check.sh -j           # JSON output
bash check.sh --lang zh    # Chinese output (default follows $LANG)
bash check.sh --version    # print version
```

Requires bash and ping (iputils-ping). No traceroute/mtr, nothing installed. If ICMP is blocked, it reports unknown instead of guessing.

Exit codes: `0` at least one carrier identified, `2` none identified, `64` bad arguments.

## Tests

```bash
bash tests/parse-test.sh   # offline classification tests, no network
```

## License

MIT
