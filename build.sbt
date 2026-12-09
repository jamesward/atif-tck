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

Compile / sourceGenerators += Def.task {
  val version = atifVersion.value
  val file    = (Compile / sourceManaged).value / "atif" / "conformance" / "BuildInfo.scala"
  IO.write(file, s"""package atif.conformance\n\nobject BuildInfo:\n    val version: String = "$version"\n""")
  Seq(file)
}.taskValue

// The shipped runner is optimized for size; the test binary links in debug mode, which is much faster.
nativeConfig ~= (_.withMode(scala.scalanative.build.Mode.releaseSize))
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
  c.withCompileOptions(c.compileOptions :+ s"-I${lean / "include"}")
    .withLinkingOptions(c.linkingOptions ++ (oracle.getPath +: runtime))
}

skillsJarsOutputDir := Some(file(".kiro/skills"))
libraryDependencies += "com.jamesward" % "skills" % "0.0.31" % Skills
