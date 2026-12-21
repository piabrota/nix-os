package piabrota.hermes

import java.net.URLEncoder
import java.nio.file.{Files, LinkOption, Path, StandardCopyOption}
import java.nio.file.attribute.PosixFilePermissions
import piabrota.lib.Sh
import scala.util.control.NonFatal

/** Hermes key_cmd for the Qwen Code subscription login. Stdout is consumed by Hermes. */
object QwenPlusToken:
  private val origin = "https://auth.qwen.ai"
  private val clientId = "qwen-code-cli"
  private val refreshSkewMs = 30_000

  def run(args: List[String]): Int =
    if args.nonEmpty then
      System.err.println("usage: qwen-plus-token")
      return 2

    try
      val path = Path.of(sys.props("user.home"), ".qwen", "subscription_credentials.json")
      val tokens = withCliLock(path) {
        require(Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS))
        val state = ujson.read(Files.readString(path).stripPrefix("\uFEFF"))
        require(state("baseUrl").str == origin && state("clientId").str == clientId)
        val current = state("tokens")
        val remaining = current("expiresAt").num - System.currentTimeMillis()
        val active = if remaining > refreshSkewMs then current else refresh(path, state, current)
        val ttl = (active("expiresAt").num - System.currentTimeMillis() - refreshSkewMs) / 1000
        require(ttl.isFinite && ttl >= 1 && active("access_token").str.nonEmpty)
        ujson.Obj("access_token" -> active("access_token").str, "expires_in" -> ttl.toLong)
      }
      println(ujson.write(tokens))
      0
    catch
      // Parse and HTTP errors can contain credentials. Keep the diagnostic generic.
      case NonFatal(_) =>
        System.err.println("Qwen Plus login unavailable. Sign in with Qwen Code as the Hermes user, or try again shortly.")
        1

  /** Qwen Code's proper-lockfile uses a sibling directory, held for the whole refresh. */
  private def withCliLock[A](path: Path)(action: => A): A =
    val lock = path.resolveSibling(path.getFileName.toString + ".lock")
    Files.createDirectory(lock)
    try action
    finally Files.delete(lock)

  private def refresh(path: Path, state: ujson.Value, current: ujson.Value): ujson.Value =
    val secret = current("refresh_token").str
    require(secret.nonEmpty)
    val form = s"grant_type=refresh_token&client_id=$clientId&refresh_token=${URLEncoder.encode(secret, "UTF-8")}"
    // Pass the refresh token through stdin, so it never appears in the process arguments.
    val result = Sh.call("curl", "--disable", "--silent", "--fail", "--max-time", "8",
      "--user-agent", "HermesAgent/1.0", "--data-binary", "@-", s"$origin/api/oauth/token")(using Sh.Opts(stdin = form))
    require(result.exitCode == 0)
    val next = ujson.read(result.out.text())
    val ttl = next("expires_in").num
    require(ttl.isFinite && ttl > refreshSkewMs / 1000 && next("access_token").str.nonEmpty &&
      next("refresh_token").str.nonEmpty)
    next("expiresAt") = System.currentTimeMillis().toDouble + ttl * 1000
    state("tokens") = next

    val mode = PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rw-------"))
    val temporary = Files.createTempFile(path.getParent, ".subscription-", ".json", mode)
    try
      Files.writeString(temporary, ujson.write(state))
      Files.move(temporary, path, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
    finally Files.deleteIfExists(temporary)
    next
