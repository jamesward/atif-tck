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

// The shipped runner is optimized; the test binary links in debug mode, which is much faster.
nativeConfig ~= (_.withMode(scala.scalanative.build.Mode.releaseSize))
Test / nativeConfig ~= (_.withMode(scala.scalanative.build.Mode.debug))

skillsJarsOutputDir := Some(file(".kiro/skills"))
libraryDependencies += "com.jamesward" % "skills" % "0.0.31" % Skills
