name := "atif-tck"

scalaVersion := "3.10.1"

enablePlugins(ScalaNativePlugin)

scalacOptions ++= Seq(
  "-language:strictEquality",
  "-deprecation",
  "-feature",
  "-Werror",
)

libraryDependencies ++= Seq(
  "io.getkyo" %% "kyo-core" % "1.0.0-RC7",
  "io.getkyo" %% "kyo-system" % "1.0.0-RC7",
  "io.getkyo" %% "kyo-schema-json" % "1.0.0-RC7",
  "dev.zio" %% "zio-test" % "2.1.27" % Test,
  "dev.zio" %% "zio-test-sbt" % "2.1.27" % Test,
)

Compile / mainClass := Some("atif.conformance.Main")

// `atif-tck --version`: the release workflow sets ATIF_TCK_VERSION; other builds say "dev". Read uncached, so the
// generated source (cached on this value) follows the environment.
val atifVersion = taskKey[String]("The version atif-tck --version reports")
atifVersion := Def.uncached(sys.env.get("ATIF_TCK_VERSION").filter(_.nonEmpty).getOrElse("dev"))

// The cases are embedded in the binary (BuiltinCases.scala): cases/ is copied to the resources under atif-cases/, with
// an INDEX of its files, and only those resources are embedded. Their SHA-256 (over each path and its bytes, in INDEX
// order) names the suite in reports and the directory they are extracted to. Uncached: they are read from cases/.
val casesResources = taskKey[(Seq[File], String)]("cases/ as resources under atif-cases/, and their SHA-256")
casesResources := Def.uncached {
  val src   = baseDirectory.value / "cases"
  val out   = (Compile / resourceManaged).value / "atif-cases"
  val files = (src ** "*").get().filter(_.isFile).map(f => IO.relativize(src, f).get.replace('\\', '/') -> f).sortBy(_._1)
  IO.delete(out)
  val sha = java.security.MessageDigest.getInstance("SHA-256")
  val copied = files.map { case (rel, f) =>
    val bytes = IO.readBytes(f)
    sha.update((rel + "\u0000" + bytes.length + "\u0000").getBytes("UTF-8"))
    sha.update(bytes)
    val target = out / rel
    IO.write(target, bytes)
    target
  }
  val index = out / "INDEX"
  IO.write(index, files.map(_._1).mkString("", "\n", "\n"))
  (index +: copied, sha.digest().map("%02x".format(_)).mkString)
}

Compile / resourceGenerators += Def.task(casesResources.value._1).taskValue

Compile / sourceGenerators += Def.task {
  val version = atifVersion.value
  val cases   = casesResources.value._2
  val file    = (Compile / sourceManaged).value / "atif" / "conformance" / "BuildInfo.scala"
  IO.write(file,
    s"""package atif.conformance\n\nobject BuildInfo:\n    val version: String = "$version"\n    val casesSha256: String = "$cases"\n""")
  Seq(file)
}.taskValue

// The shipped runner is optimized for size; the test binary links in debug mode, which is much faster.
nativeConfig ~= (_.withMode(scala.scalanative.build.Mode.releaseSize))
nativeConfig ~= (_.withEmbedResources(true).withResourceIncludePatterns(Seq("/atif-cases/**")))
Test / nativeConfig ~= (_.withMode(scala.scalanative.build.Mode.debug))

// The Lean oracle is linked into the runner (Oracle.scala, resources/scala-native/atif_oracle.c): its static library
// (`lake build Atif:static` in lean/) and the Lean runtime's. It imports only Lean's Init and Std, so none of the Lean
// compiler is linked.
val leanPrefix = taskKey[File]("The Lean toolchain that lean/lean-toolchain pins (lean --print-prefix in lean/)")
leanPrefix := Def.uncached {
  val dir = baseDirectory.value / "lean"
  try file(scala.sys.process.Process(Seq("lean", "--print-prefix"), dir).!!.trim)
  catch { case e: Exception => sys.error(s"cannot find Lean (is elan on the PATH?): ${e.getMessage}") }
}

nativeConfig := Def.uncached {
  val c      = nativeConfig.value
  val lean   = leanPrefix.value
  val oracle = baseDirectory.value / "lean" / ".lake" / "build" / "lib" / "libatif_Atif.a"
  if (!oracle.exists) sys.error(s"$oracle is missing: run `lake build Atif:static` in lean/ first")
  val runtime =
    if (scala.util.Properties.isMac)
      Seq(s"-L${lean / "lib" / "lean"}", "-lInit", "-lStd", "-lleanrt", "-lcadical", s"${lean / "lib" / "libuv.a"}",
        s"${lean / "lib" / "libgmp.a"}", "-lc++", "-lm", "-Wl,-dead_strip")
    else
      Seq(s"-L${lean / "lib" / "lean"}", "-Wl,--start-group", "-lInit", "-lStd", "-lleanrt", "-lcadical", "-Wl,--end-group",
        s"${lean / "lib" / "libc++.a"}", s"${lean / "lib" / "libc++abi.a"}", s"${lean / "lib" / "libuv.a"}",
        s"${lean / "lib" / "libgmp.a"}", "-lpthread", "-ldl", "-lrt", "-lm", "-Wl,--exclude-libs,ALL", "-Wl,--gc-sections")
  // The oracle's hash, as a define: sbt caches nativeLink by its configuration, not by the files the linking options
  // name, so without it a rebuilt oracle would not be relinked.
  val oracleHash = sbt.io.Hash.toHex(sbt.io.Hash(oracle)).take(16)
  c.withCompileOptions(c.compileOptions ++ Seq(s"-I${lean / "include"}", s"-DATIF_ORACLE_HASH=$oracleHash"))
    .withLinkingOptions(c.linkingOptions ++ (oracle.getPath +: runtime))
}

skillsJarsOutputDir := Some(file(".kiro/skills"))
libraryDependencies += "com.jamesward" % "skills" % "0.0.31" % Skills
