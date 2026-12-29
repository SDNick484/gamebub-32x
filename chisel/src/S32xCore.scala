import chisel3._
import net.gamebub.framework.Core
import net.gamebub.framework.interface._

/** The framework interfaces of rtl/gamebub/shell/gb_s32x_shell.sv, which holds all of the logic. */
class S32xInterfaces extends Bundle {
  val clocks = new ClocksV0(
    // From rtl/gamebub/shell/gb_clocks.sv: 1181.25 MHz / 22, / 40, / 7
    clockSystemHz = 53_693_182,
    clockDisplayHz = 29_531_250,
    clockSpiHz = 168_750_000,
  )
  val video = new VideoV0(
    videoWidth = 320,
    videoHeight = 224,
    colorDepthR = 5,
    colorDepthG = 5,
    colorDepthB = 5,
    framePeriod = 262.0 * 3420.0 / 53_693_182.0,
  )
  val audio = new AudioV0()
  val host = new HostV0()
  val input = new InputExtendedV0(numSlots = 2)
  val sdram = new SdramV0(chips = 1)
}

/** The Genesis alone. Without an SRAM interface, the framework keeps the SRAM deselected.
  * Build with the GENESIS_ONLY define. */
class GenesisCore extends Module with Core {
  val io = IO(new S32xInterfaces)
  bindExtModule("gb_s32x_shell", io)
}

/** The full 32X (framebuffers in the SRAM). */
class S32xCore extends Module with Core {
  val io = IO(new S32xInterfaces {
    val sram = new SramV0()
  })
  bindExtModule("gb_s32x_shell", io)
}
