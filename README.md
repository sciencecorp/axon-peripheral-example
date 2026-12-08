# axon-peripheral-example

A working peripheral for the AxonProbe devkits: an FPGA module plus the driver
that talks to it. Clone it, swap in your own peripheral, build, deploy.

The example is `axon_test_source`, a synthetic data source. You configure it
with a channel count and a sample rate, and it streams generated neural-looking
data. Use it to check your setup works before you have real hardware to read
from, or as the starting point for your own peripheral.

## Quick start

```bash
git submodule update --init --recursive

synapsectl peripherals build both . --profile nerv512u-devkit
synapsectl -u "your-device-identifier" peripherals deploy both . --profile nerv512u-devkit
```

`build` cross-compiles the driver and the FPGA bitstream and packages them into
`dist/`. `deploy` installs them on the device. Building the bitstream runs
Lattice Radiant, so you need `LM_LICENSE_FILE` set; the driver half doesn't.

Both halves are optional. Use `driver` or `gateware` in place of `both` to
build just one. The driver takes its channel limit from the gateware's build
summary, so build the gateware for that profile before building the driver.
`scifi_axon_gateware_limits` (from scifi-peripheral-sdk 0.4.0) reads that
summary and fails the configure step if the gateware is missing or older than
its `peripheral.yaml`. The RTL gets the same limit as `MAX_TX_PAYLOAD_WORDS`
because each profile sets `fpga.max_payload_parameter: true`.

## Target profiles

Each devkit is a separate build target. Pick one per build:

|                   | `via`                | `via-devkit`               | `nerv512u-devkit`               |
| ----------------- | -------------------- | -------------------------- | ------------------------------- |
| Board             | Via implant (scIR)   | Via devkit                 | NeRV512U devkit                 |
| FPGA              | `LIFCL-17-8UWG72C`   | `LIFCL-17-9SG72C`          | `LIFCL-33U-9CTG104C`            |
| Logic / block RAM | 16,640 LUT / 432 KB  | 16,640 LUT / 432 KB        | 33,000 LUT / 1,008 KB           |
| Peripheral clock  | 40 MHz               | 40 MHz                     | 40 MHz                          |
| Gateware project  | `src/gateware/via/`  | `src/gateware/via-devkit/` | `src/gateware/nerv512u-devkit/` |

Every board uses the same peripheral interface, so the RTL in
`src/gateware/axon_test_source_peripheral.sv` and the tests in
`src/gateware/test/` are shared. Only the generated files differ, and those
live in the per-profile directories.

`--profile` is required, because this repo supports more than one. It picks
the gateware project to build and tells the driver which board it is compiling
for. Those have to match: the driver paces samples in the profile's clock ticks and
caps channels at the profile's packet size, which differs between boards
(via-devkit's serdes link carries smaller packets), so a driver built for the
wrong profile can request frames the gateware drops.

You can set `SYNAPSE_GATEWARE_PROFILE` instead of passing the flag each time.

## What's in here

- `src/driver/axon_test_source_peripheral.{h,cpp}` — the driver. Starts and
  stops the gateware's generator and unpacks the samples it sends back.
- `src/driver/axon_test_source_constants.h` — the message opcodes the driver
  and the FPGA agree on, the advertised limits, and the per-board clock rate.
- `src/driver/axon_test_source_plugin.cpp` — registration. Declares which
  peripheral IDs this plugin handles.
- `src/gateware/` — the FPGA side, one project per board. See
  `src/gateware/README.md`.
- `manifest.json` — name, version, and the peripheral IDs the plugin claims.
- `CMakeLists.txt` — builds the driver.

## Using it for your own peripheral

1. Replace `src/driver/axon_test_source_*`. Your class inherits
   `scifi::plugin::RecordPluginWithLimits<YourPeripheral>`, passing itself as
   the template argument, and implements its pure virtuals.
2. Replace the RTL in `src/gateware/` and the message opcodes in
   `axon_test_source_constants.h` to match.
3. Set your peripheral IDs in the plugin shim and in `manifest.json`. Contact
   Science if you need IDs assigned.
4. Update `name` and `version` in `manifest.json`, and `OUTPUT_NAME` in
   `CMakeLists.txt`.
5. If you only target one board, delete the other `src/gateware/<profile>/`
   directories and remove them from `AXON_KNOWN_PROFILES` in `CMakeLists.txt` and
   from the clock table in `axon_test_source_constants.h`. `--profile` then
   becomes optional.

## Building against a local SDK

If you are working on an SDK build that hasn't been published yet, drop the
`.deb` into `sdk/` and it will be used instead of the released version. There
are two, one per half:

```bash
cp path/to/scifi-peripheral-sdk_*.deb sdk/      # driver
cp path/to/axon-peripheral-sdk_*.deb sdk/       # gateware
```

While a `.deb` is sitting in `sdk/` the released version is never fetched, so
remove it to go back. `sdk/*.deb` is gitignored.
