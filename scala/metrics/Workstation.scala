package piabrota.metrics

import java.nio.charset.StandardCharsets.UTF_8
import scala.collection.immutable.VectorMap

import piabrota.lib.Sh
import Json.*

private[metrics] object Workstation:
  private def numeric(d: Json, keys: String*): Obj =
    Obj(VectorMap.from(keys.map(k => k -> d(k)).filter((_, v) => finite(v))))

  // Keep an explicit schema at both publication boundaries. A new collector field is private by default.
  def publicData(d: Json): Option[Obj] =
    val cpu = d("cpu")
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
        "gpu" -> numeric(d("gpu"), "usage_pct", "vram_used_bytes", "vram_total_bytes", "temp_c"),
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
    val gpu = Sh.outOpt("/usr/bin/timeout", "3s", "/usr/bin/nvidia-smi",
      "--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu", "--format=csv,noheader,nounits")
      .flatMap(_.linesIterator.nextOption()).toSeq.flatMap(_.split(",").map(_.trim.toLongOption))
    val gpuFields = Vector("usage_pct" -> 1L, "vram_used_bytes" -> 1048576L,
      "vram_total_bytes" -> 1048576L, "temp_c" -> 1L).zip(gpu).flatMap {
      case ((key, scale), Some(value)) => Some(key -> num(value * scale))
      case _ => None
    }
    val extra = VectorMap("system" -> Obj(VectorMap("os" -> Str(version.getOrElse("Ubuntu")))),
      "gpu" -> Obj(VectorMap.from(gpuFields))) ++ temp.map(t => "cpu_temp_c" -> num(t))
    Json.write(publicData(Obj(d.fields ++ extra)).get) + "\n"

  def fromBytes(bytes: Array[Byte]): Option[Array[Byte]] =
    Json.parse(String(bytes, UTF_8)).flatMap(publicData).map(d => (Json.write(d) + "\n").getBytes(UTF_8))
