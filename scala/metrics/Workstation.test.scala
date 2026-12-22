package piabrota.metrics

class WorkstationTest extends munit.FunSuite:
  test("NVIDIA CSV and PCIe counters retain units, missing values, and zero activity"):
    val gpu = Workstation.decodeGpu(
      Some("100, 3888, 24564, 51, 16, 2715, 10251, 152.10, 450.00, 0, [N/A], P2"),
      Some("# gpu rxpci txpci\n# Idx MB/s MB/s\n 0 119 31\n"))
    assertEquals(gpu("power_w"), Json.num(152.1))
    assertEquals(gpu("pstate"), Json.Str("P2"))
    assertEquals(gpu("memory_activity_pct"), Json.num(16L))
    assertEquals(gpu("graphics_clock_mhz"), Json.num(2715L))
    assertEquals(gpu("vram_used_bytes"), Json.num(3888L * 1048576))
    assertEquals(gpu("encoder_pct"), Json.num(0L))
    assertEquals(gpu("decoder_pct"), Json.Null)
    assertEquals(gpu("pcie_rx_mb_per_s"), Json.num(119L))
    assertEquals(gpu("pcie_tx_mb_per_s"), Json.num(31L))
