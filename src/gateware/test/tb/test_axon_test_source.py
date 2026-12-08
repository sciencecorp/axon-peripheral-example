"""cocotb tests for the axon_test_source peripheral.

The DUT is configured with a channel count and a per-frame sample period, then
streams DATA_FRAME packets of incrementing-counter payload — one frame per
period — until STOP_STREAM. These tests drive the command frames and check the
emitted data ramp.

# CUSTOMIZE: this file is a starter, NOT auto-regenerated. Hand-edits are
# expected and preserved by ``axon-peripheral-sdk generate``.
"""
from __future__ import annotations

import os
import struct

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer, with_timeout
from cocotb.utils import get_time_from_sim_steps
from cocotbext.axi import (
    AxiStreamBus,
    AxiStreamFrame,
    AxiStreamSink,
    AxiStreamSource,
)

from axon_peripheral_sdk.profiles.paths import (
    framework_sv_sources,
    resolve_install_path,
)
from axon_peripheral_sdk.sim.cocotb_runner import cocotb_pytest_runner
from axon_peripheral_sdk.sim.frames import generate_packet, parse_packet


# 40 MHz — clkmc on every target profile. The peripheral is fully synchronous
# and every assertion below counts cycles rather than nanoseconds, so this
# value is cosmetic and the suite is shared unchanged across profiles.
CLK_PERIOD_NS = 25

# Message-type opcodes — must match axon_test_source_peripheral.sv.
MSG_CONFIGURE = 0x0052
MSG_START_STREAM = 0x0054
MSG_STOP_STREAM = 0x0055
MSG_DATA_FRAME = 0x0056


async def _reset(dut) -> None:
    """Apply an active-high reset pulse to the DUT."""
    dut.rst.value = 1
    await Timer(50, unit="ns")
    dut.rst.value = 0


def _make_source(dut) -> AxiStreamSource:
    return AxiStreamSource(
        AxiStreamBus.from_prefix(dut, "rx"),
        dut.clk,
        dut.rst,
        reset_active_level=True,
        byte_size=32,
    )


def _make_sink(dut) -> AxiStreamSink:
    return AxiStreamSink(
        AxiStreamBus.from_prefix(dut, "tx"),
        dut.clk,
        dut.rst,
        reset_active_level=True,
        byte_size=32,
    )


def _configure_payload(channel_count: int, sample_period: int) -> bytes:
    """CONFIGURE payload: word0 = channel_count, word1 = sample_period (LE)."""
    return struct.pack("<II", channel_count, sample_period)


async def _send(source: AxiStreamSource, msg_type: int, payload: bytes) -> None:
    beats = generate_packet(msg_type=msg_type, payload=payload)
    await source.send(AxiStreamFrame(tdata=beats))


def _data_words(payload: bytes) -> list[int]:
    """Unpack a DATA_FRAME payload into its 32-bit words."""
    assert len(payload) % 4 == 0, f"payload not word-aligned: {len(payload)} bytes"
    return list(struct.unpack(f"<{len(payload) // 4}I", payload))


# Per-channel delay offsets (samples) — must match DELAY_LUT in
# axon_test_source_peripheral.sv. Channel 0 is the live reference (offset 0).
DELAY_LUT = [0, 107, 188, 3, 210, 212, 206, 77]


def _sample16(word: int) -> int:
    """Interpret a payload word's low 16 bits as a signed sample."""
    s = word & 0xFFFF
    return s - 0x10000 if s & 0x8000 else s


@cocotb.test()
async def test_configure_and_stream(dut) -> None:
    """Configure 4 channels, start, and check we get well-formed, varying frames."""
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, unit="ns").start())
    await _reset(dut)

    source = _make_source(dut)
    sink = _make_sink(dut)

    channel_count = 4
    await _send(source, MSG_CONFIGURE, _configure_payload(channel_count, 20))
    await _send(source, MSG_START_STREAM, b"")

    ch0_samples = []
    for _ in range(40):
        frame = await sink.recv()
        msg_type, payload = parse_packet(list(frame.tdata))
        assert msg_type == MSG_DATA_FRAME, f"unexpected msg_type {msg_type:#06x}"

        words = _data_words(payload)
        assert len(words) == channel_count, (
            f"expected {channel_count} words, got {len(words)}"
        )
        ch0_samples.append(_sample16(words[0]))

    # The signal is a real LFP+spike synth, not a constant — channel 0 must move.
    assert len(set(ch0_samples)) > 1, f"channel 0 never varied: {ch0_samples}"


@cocotb.test()
async def test_per_channel_delay(dut) -> None:
    """Each channel is the same master signal delayed by its DELAY_LUT offset.

    The synth (LFP + spikes + noise) is deterministic and one master sample is
    produced per frame, so channel c at frame f equals channel 0 at frame
    (f - DELAY_LUT[c]). Offsets are pseudo-random, not linear in c.
    """
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, unit="ns").start())
    await _reset(dut)

    source = _make_source(dut)
    sink = _make_sink(dut)

    channels = [1, 2, 3]                       # check these against channel 0
    channel_count = max(channels) + 1
    max_off = max(DELAY_LUT[c] for c in channels)

    await _send(source, MSG_CONFIGURE, _configure_payload(channel_count, 20))
    await _send(source, MSG_START_STREAM, b"")

    frames = []
    for _ in range(max_off + 40):              # enough for the deepest offset to fill
        frame = await sink.recv()
        _, payload = parse_packet(list(frame.tdata))
        frames.append([_sample16(w) for w in _data_words(payload)])

    checked = 0
    for c in channels:
        off = DELAY_LUT[c]
        for f in range(off, len(frames)):
            assert frames[f][c] == frames[f - off][0], (
                f"delay mismatch ch{c} (offset {off}) frame {f}: "
                f"{frames[f][c]} != ch0[f-{off}]={frames[f - off][0]}"
            )
            checked += 1
    assert checked > 0

    # Offsets must not be a linear ramp (the whole point of this change).
    assert DELAY_LUT[1:4] != [DELAY_LUT[1] * i for i in range(1, 4)]


@cocotb.test()
async def test_stop_halts_stream(dut) -> None:
    """After STOP_STREAM, no further DATA_FRAME should arrive."""
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, unit="ns").start())
    await _reset(dut)

    source = _make_source(dut)
    sink = _make_sink(dut)

    await _send(source, MSG_CONFIGURE, _configure_payload(2, 20))
    await _send(source, MSG_START_STREAM, b"")

    # Receive at least one frame so we know streaming is live.
    await sink.recv()

    await _send(source, MSG_STOP_STREAM, b"")

    # Drain whatever was already queued/in-flight, then assert quiet.
    await ClockCycles(dut.clk, 200)
    sink.clear()
    await ClockCycles(dut.clk, 500)
    assert sink.empty(), "DATA_FRAME received after STOP_STREAM"


@cocotb.test()
async def test_no_stream_before_start(dut) -> None:
    """CONFIGURE alone (no START_STREAM) must not produce any data."""
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, unit="ns").start())
    await _reset(dut)

    source = _make_source(dut)
    sink = _make_sink(dut)

    await _send(source, MSG_CONFIGURE, _configure_payload(8, 20))
    await ClockCycles(dut.clk, 500)
    assert sink.empty(), "DATA_FRAME received before START_STREAM"


# --- CONFIGURE channel_count limit (MAX_TX_PAYLOAD_WORDS) ---------------------
#
# Contract: channel_count (all 32 bits of word0) in 1..MAX_TX_PAYLOAD_WORDS is
# applied together with sample_period; anything else rejects the whole command,
# so neither field changes and the prior configuration keeps streaming.

# Passed to the testbench by test_runner. Differs from the wrapper's default (16)
# so the boundary tests only pass if the parameter override reaches the DUT.
MAX_TX_PAYLOAD_WORDS = 12

# Prior configuration every rejection test starts from. Periods are far longer
# than a MAX-word frame so the frame period is set by sample_period alone.
PRIOR_CHANNELS = 3
PRIOR_PERIOD = 120
ALT_PERIOD = 400
FRAMES_PER_CHECK = 8
FRAME_TIMEOUT_CYCLES = 4 * ALT_PERIOD


async def _start(dut) -> tuple[AxiStreamSource, AxiStreamSink]:
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, unit="ns").start())
    await _reset(dut)
    return _make_source(dut), _make_sink(dut)


async def _recv_frame(sink: AxiStreamSink) -> tuple[float, int]:
    """Receive one DATA_FRAME; return (first-beat time in clock cycles, word count)."""
    frame = await with_timeout(
        sink.recv(), FRAME_TIMEOUT_CYCLES * CLK_PERIOD_NS, "ns"
    )
    msg_type, payload = parse_packet(list(frame.tdata))
    assert msg_type == MSG_DATA_FRAME, f"unexpected msg_type {msg_type:#06x}"
    # The sink's own capture time, not when recv() returned: frames can queue.
    start_ns = get_sim_time_ns(frame.sim_time_start)
    return start_ns / CLK_PERIOD_NS, len(_data_words(payload))


def get_sim_time_ns(sim_steps: int) -> float:
    return get_time_from_sim_steps(sim_steps, unit="ns")


async def _recv_frames(sink: AxiStreamSink, count: int) -> list[tuple[float, int]]:
    return [await _recv_frame(sink) for _ in range(count)]


def _intervals(frames: list[tuple[float, int]]) -> list[float]:
    return [b[0] - a[0] for a, b in zip(frames, frames[1:])]


def _assert_word_counts(frames: list[tuple[float, int]], expected: int, ctx: str) -> None:
    counts = [n for _, n in frames]
    assert all(n == expected for n in counts), (
        f"{ctx}: expected every frame to carry {expected} words, got {counts}"
    )


async def _stream_prior_config(
    source: AxiStreamSource, sink: AxiStreamSink
) -> list[float]:
    """Apply the prior configuration, start, and return its steady frame intervals."""
    await _send(source, MSG_CONFIGURE, _configure_payload(PRIOR_CHANNELS, PRIOR_PERIOD))
    await _send(source, MSG_START_STREAM, b"")
    await _recv_frame(sink)  # first frame's timing depends on when START landed
    frames = await _recv_frames(sink, FRAMES_PER_CHECK)
    _assert_word_counts(frames, PRIOR_CHANNELS, "prior configuration")
    return _intervals(frames)


async def _assert_configure_rejected(
    dut, channel_word: int, rejected_period: int = ALT_PERIOD
) -> None:
    """A CONFIGURE with this word0 changes neither channel_count nor sample_period."""
    source, sink = await _start(dut)
    baseline = await _stream_prior_config(source, sink)

    await _send(source, MSG_CONFIGURE, _configure_payload(channel_word, rejected_period))
    await with_timeout(source.wait(), FRAME_TIMEOUT_CYCLES * CLK_PERIOD_NS, "ns")
    frames = await _recv_frames(sink, FRAMES_PER_CHECK + 1)

    _assert_word_counts(frames, PRIOR_CHANNELS, f"after rejected word0={channel_word:#x}")
    after = _intervals(frames)
    assert set(after) == set(baseline), (
        f"frame period changed after rejected word0={channel_word:#x}: "
        f"before {baseline}, after {after}"
    )


@cocotb.test()
async def test_configure_at_max_channels_is_accepted(dut) -> None:
    """channel_count == MAX_TX_PAYLOAD_WORDS is applied: frames carry MAX words."""
    source, sink = await _start(dut)
    await _send(source, MSG_CONFIGURE, _configure_payload(MAX_TX_PAYLOAD_WORDS, PRIOR_PERIOD))
    await _send(source, MSG_START_STREAM, b"")
    frames = await _recv_frames(sink, FRAMES_PER_CHECK)
    _assert_word_counts(frames, MAX_TX_PAYLOAD_WORDS, "CONFIGURE at MAX")


@cocotb.test()
async def test_configure_above_max_channels_is_rejected(dut) -> None:
    """channel_count == MAX+1 is rejected; the prior channel count keeps streaming."""
    await _assert_configure_rejected(dut, MAX_TX_PAYLOAD_WORDS + 1)


@cocotb.test()
async def test_configure_zero_channels_is_rejected(dut) -> None:
    """channel_count == 0 is rejected; the prior channel count keeps streaming."""
    await _assert_configure_rejected(dut, 0)


@cocotb.test()
async def test_configure_channel_word_with_high_bits_is_rejected(dut) -> None:
    """word0 = 0x0001_0001 is rejected whole, not truncated to its valid low half."""
    await _assert_configure_rejected(dut, 0x0001_0001)


@cocotb.test()
async def test_configure_channel_word_with_bit31_set_is_rejected(dut) -> None:
    """word0 = 0x8000_0005 (bit 31 set, low bits a valid count) is rejected whole."""
    await _assert_configure_rejected(dut, 0x8000_0005)


@cocotb.test()
async def test_rejected_configure_keeps_prior_sample_period(dut) -> None:
    """A rejected CONFIGURE's sample_period is not applied; frame rate is unchanged.

    Uses a shorter period than the prior one (the other rejection tests use a
    longer one), so a leak in either direction is caught. The control case — the same period in a valid CONFIGURE does change the
    rate — is in test_valid_configure_after_rejected_is_applied.
    """
    await _assert_configure_rejected(dut, MAX_TX_PAYLOAD_WORDS + 1, PRIOR_PERIOD // 2)


@cocotb.test()
async def test_valid_configure_after_rejected_is_applied(dut) -> None:
    """A valid CONFIGURE sent right behind a rejected one is parsed and applied."""
    source, sink = await _start(dut)
    baseline = await _stream_prior_config(source, sink)

    new_channels = PRIOR_CHANNELS + 2
    # Back-to-back: the valid command's header follows the rejected one's last beat.
    await _send(source, MSG_CONFIGURE, _configure_payload(MAX_TX_PAYLOAD_WORDS + 1, PRIOR_PERIOD))
    await _send(source, MSG_CONFIGURE, _configure_payload(new_channels, ALT_PERIOD))
    await with_timeout(source.wait(), FRAME_TIMEOUT_CYCLES * CLK_PERIOD_NS, "ns")

    # Frames already in flight may still use the prior config; once the new
    # count appears, every later frame must carry it.
    seen = []
    while True:
        frame = await _recv_frame(sink)
        seen.append(frame[1])
        if frame[1] == new_channels:
            break
        assert frame[1] == PRIOR_CHANNELS, f"unexpected word counts {seen}"
        assert len(seen) <= 3, f"new channel count never applied: {seen}"

    frames = await _recv_frames(sink, FRAMES_PER_CHECK + 1)
    _assert_word_counts(frames, new_channels, "after valid CONFIGURE")
    after = _intervals(frames)
    # The contract fixes the period, not frame-length overhead, so allow a few
    # cycles for the extra channels; MAX words cannot bridge the 280-cycle gap.
    expected_shift = ALT_PERIOD - PRIOR_PERIOD
    shifts = {a - b for a in set(after) for b in set(baseline)}
    assert all(abs(d - expected_shift) <= 4 for d in shifts), (
        f"sample_period not applied: intervals before {baseline}, after {after}, "
        f"expected a shift of {expected_shift} cycles"
    )


# src/gateware/ — the shared root above the per-profile project dirs
# (via-devkit/, nerv512u-devkit/). The peripheral RTL and this testbench are
# profile-agnostic and live here once; only the generated top/seed/transport
# files differ per profile, and the sim never compiles those.
_GATEWARE_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


@pytest.mark.parametrize(
    "testcase",
    [
        "test_configure_and_stream",
        "test_per_channel_delay",
        "test_stop_halts_stream",
        "test_no_stream_before_start",
        "test_configure_at_max_channels_is_accepted",
        "test_configure_above_max_channels_is_rejected",
        "test_configure_zero_channels_is_rejected",
        "test_configure_channel_word_with_high_bits_is_rejected",
        "test_configure_channel_word_with_bit31_set_is_rejected",
        "test_rejected_configure_keeps_prior_sample_period",
        "test_valid_configure_after_rejected_is_applied",
    ],
)
def test_runner(testcase: str) -> None:
    """pytest entrypoint — runs the cocotb suite under Questa/Verilator.

    # CUSTOMIZE: edit ``sources`` to add additional SV files. The list below
    # is seeded from ``peripheral.yaml`` at codegen time, but hand-edits here
    # are preserved across ``axon-peripheral-sdk generate``.
    """
    cocotb_pytest_runner(
        sources=_sources(),
        toplevel="axon_test_source_tb",
        test_module=__name__,
        testcase=[testcase],
        params={"MAX_TX_PAYLOAD_WORDS": str(MAX_TX_PAYLOAD_WORDS)},
        sim=_SIM,
        # Absolute: the SDK's Questa branch runs qrun with cwd=build_dir, so a
        # relative default puts the results XML at sim_build/sim_build/.
        build_dir=os.path.abspath("sim_build"),
    )


# `axon-peripheral-sdk sim --sim <name>` selects the simulator through SIM.
_SIM = os.getenv("SIM", "verilator")


def _sources() -> list[str]:
    return [
        # SDK framework SV (axi4_stream_interface) the peripheral + tb ports
        # bind to — resolved from the repo (dev) or the staged .deb assets.
        *framework_sv_sources(),
        os.path.join(_GATEWARE_ROOT, "axon_test_source_peripheral.sv"),
        os.path.join(_GATEWARE_ROOT, "test", "tb", "axon_test_source_tb.sv"),
    ]


@pytest.mark.parametrize("max_words", [0, 16384])
def test_out_of_range_max_payload_fails_elaboration(
    max_words: int, tmp_path, capfd
) -> None:
    """MAX_TX_PAYLOAD_WORDS outside 1..16383 hits $fatal before any test runs."""
    with pytest.raises((Exception, SystemExit)) as excinfo:
        cocotb_pytest_runner(
            sources=_sources(),
            toplevel="axon_test_source_tb",
            test_module=__name__,
            testcase=["test_configure_at_max_channels_is_accepted"],
            params={"MAX_TX_PAYLOAD_WORDS": str(max_words)},
            build_dir=str(tmp_path / "sim_build"),
            sim=_SIM,
        )
    out, err = capfd.readouterr()
    log = f"{out}\n{err}\n{excinfo.value}"
    # Verilator runs elaboration-time $fatal at time 0; Questa stops in vopt/vsim.
    assert "fatal" in log.lower(), f"build failed without a $fatal:\n{log[-3000:]}"
