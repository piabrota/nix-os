package piabrota.metrics

import java.nio.charset.StandardCharsets.UTF_8
import scala.collection.immutable.VectorMap

import piabrota.lib.Sh
import Json.*

private[metrics] object Workstation:
  private val gpuCounters = Vector(
    ("usage_pct", "utilization.gpu", 1),
    ("vram_used_bytes", "memory.used", 1048576),
    ("vram_total_bytes", "memory.total", 1048576),
    ("temp_c", "temperature.gpu", 1),
    ("memory_activity_pct", "utilization.memory", 1),
    ("graphics_clock_mhz", "clocks.current.graphics", 1),
    ("memory_clock_mhz", "clocks.current.memory", 1),
    ("power_w", "power.draw", 1),
    ("power_limit_w", "power.limit", 1),
    ("encoder_pct", "utilization.encoder", 1),
    ("decoder_pct", "utilization.decoder", 1),
  )
  private val pcieCounters = Vector("pcie_rx_mb_per_s", "pcie_tx_mb_per_s")

  private def performanceState(gpu: Json): Option[(String, Json)] = gpu("pstate") match
    case state @ Str(value) if value.matches("P([0-9]|1[0-5])") => Some("pstate" -> state)
    case _ => None

  private def measurement(raw: String, scale: Int): Option[Num] =
    raw.trim.toDoubleOption.map(_ * scale).filter(v => v.isFinite && v >= 0).map(num)

  def decodeGpu(query: Option[String], traffic: Option[String]): Obj =
    val csv = query.flatMap(_.linesIterator.nextOption()).fold(Vector.empty[String])(_.split(",", -1).toVector)
    val counters = gpuCounters.zip(csv).flatMap { case ((key, _, scale), value) =>
      measurement(value, scale).map(key -> _)
    }
    val state = csv.lift(gpuCounters.size).flatMap { raw =>
      performanceState(Obj(VectorMap("pstate" -> Str(raw.trim))))
    }
    // dmon columns are GPU index, receive rate, transmit rate (MB/s).
    val pcie = traffic.toVector.flatMap(_.linesIterator)
      .map(_.trim.split("\\s+").toVector).find(_.headOption.contains("0")).toVector
      .flatMap(row => pcieCounters.zip(row.drop(1)).flatMap { case (key, value) =>
        measurement(value, 1).map(key -> _)
      })
    Obj(VectorMap.from(counters ++ state ++ pcie))

  private def numeric(d: Json, keys: String*): Obj =
    Obj(VectorMap.from(keys.map(k => k -> d(k)).filter((_, v) => finite(v))))

  // Keep an explicit schema at both publication boundaries. A new collector field is private by default.
  def publicData(d: Json): Option[Obj] =
    val cpu = d("cpu")
    val gpu = d("gpu")
    val gpuNumbers = numeric(gpu, (gpuCounters.map(_._1) ++ pcieCounters)*)
    def numbers(j: Json): Arr = j match
      case Arr(v) => Arr(v.filter(finite))
      case _      => Arr(Vector.empty)
    val warming = Option.when(cpu("warming") == Bool(true))("warming" -> Bool(true))
    val os = d("system")("os") match
      case Str(s) if s.matches("Ubuntu [0-9]{2}\\.[0-9]{2}(\\.[0-9]{1,3})?( LTS)?") => Str(s)
      case _ => Str("Ubuntu")
    Option.when(d("host") == Str("piabrota3") && d("v") == num(1L) && finite(d("ts"))) {
      Obj(numeric(d, "v", "ts", "interval", "uptime_s", "vcpus", "procs_total", "cpu_temp_c").fields ++ VectorMap(
        "host" -> Str("piabrota3"),
        "label" -> Str("piabrota3"),
        "system" -> Obj(VectorMap("os" -> os)),
        "cpu" -> Obj(numeric(cpu, "total_pct").fields.updated("cores", numbers(cpu("cores"))) ++ warming),
        "load" -> numbers(d("load")),
        "mem" -> numeric(d("mem"), "total", "used", "available", "swap_total", "swap_used"),
        "disk" -> numeric(d("disk"), "root_total", "root_used"),
        "gpu" -> Obj(gpuNumbers.fields ++ performanceState(gpu)),
      ))
    }

  def sample(raw: String): String =
    val d = Json.parse(raw).collect { case d: Obj => d }.get
    val version = Awk.read("/etc/os-release").toSeq.flatMap(_.linesIterator)
      .find(_.startsWith("PRETTY_NAME=")).map(_.stripPrefix("PRETTY_NAME=").stripPrefix("\"").stripSuffix("\""))
    val temp = Host.listing("/sys/class/hwmon").flatMap { name =>
      val dir = s"/sys/class/hwmon/$name"
      Host.listing(dir).filter(_.matches("temp[0-9]+_label")).flatMap { file =>
        val packageSensor = Awk.read(s"$dir/$file").exists { label =>
          label.trim.startsWith("Package id ") || label.trim == "Tctl"
        }
        Option.when(packageSensor)(file.stripSuffix("_label")).flatMap { sensor =>
          Awk.read(s"$dir/${sensor}_input").flatMap(_.trim.toLongOption).map(_ / 1000.0)
        }
      }
    }.maxOption
    val query = (gpuCounters.map(_._2) :+ "pstate").mkString(",")
    val readings = Sh.outOpt("/usr/bin/timeout", "3s", "/usr/bin/nvidia-smi", "-i", "0",
      s"--query-gpu=$query", "--format=csv,noheader,nounits")
    val traffic = readings.flatMap(_ =>
      Sh.outOpt("/usr/bin/timeout", "2s", "/usr/bin/nvidia-smi", "dmon", "-i", "0", "-s", "t", "-c", "1"))
    val extra = VectorMap("system" -> Obj(VectorMap("os" -> Str(version.getOrElse("Ubuntu")))),
      "gpu" -> decodeGpu(readings, traffic)) ++ temp.map(t => "cpu_temp_c" -> num(t))
    Json.write(publicData(Obj(d.fields ++ extra)).get) + "\n"

  def fromBytes(bytes: Array[Byte]): Option[Array[Byte]] =
    Json.parse(String(bytes, UTF_8)).flatMap(publicData).map(d => (Json.write(d) + "\n").getBytes(UTF_8))
