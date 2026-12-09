// Reproduces the zio-evals findings in reports/first-pass-zio-evals.md by calling Atif.decode directly.
// Run with: scala-cli run adapters/zio-evals/repro.scala (pinned to 0.5.0, the version with those findings;
// with `--dep com.jamesward::zio-evals:<compliance build>`, every finding is rejected and 1.0 is read as 1).
//> using scala 3.10.1
//> using dep com.jamesward::zio-evals:0.5.0
//> using javaOpt --sun-misc-unsafe-memory-access=allow

import com.jamesward.zio_evals.atif.Atif
import zio.json.*

def doc(root: String = "\"schema_version\":\"ATIF-v1.8\",", step: String = "\"step_id\":1", agentStep: String = "", fm: String = "") =
  s"""{$root"agent":{"name":"a","version":"1"},"steps":[{$step,"source":"user","message":"hi"}$agentStep]$fm}"""

def show(name: String, json: String): Unit =
  println(f"$name%-34s ${Atif.decode(json).fold(e => "rejected: " + e.take(110), t => "ACCEPTED (step_id=" + t.steps.head.stepId + ", schema_version=" + t.schemaVersion.wire + ")")}")

@main def repro(): Unit =
  show("missing schema_version", doc(root = ""))
  show("step_id \"1\"", doc(step = "\"step_id\":\"1\""))
  show("step_id 1.0", doc(step = "\"step_id\":1.0"))
  show("step_id 1e0", doc(step = "\"step_id\":1e0"))
  show("llm_call_count \"1\"", doc(step = "\"step_id\":1,\"llm_call_count\":\"1\""))
  show("total_cost_usd \"0.5\"", doc(fm = ",\"final_metrics\":{\"total_cost_usd\":\"0.5\"}"))
  show("total_prompt_tokens \"10\"", doc(fm = ",\"final_metrics\":{\"total_prompt_tokens\":\"10\"}"))
  show("prompt_tokens \" 10 \"", doc(agentStep = ",{\"step_id\":2,\"source\":\"agent\",\"message\":\"x\",\"metrics\":{\"prompt_tokens\":\" 10\"}}"))
  show("tool_call without arguments", doc(agentStep = ",{\"step_id\":2,\"source\":\"agent\",\"message\":\"x\",\"tool_calls\":[{\"tool_call_id\":\"c\",\"function_name\":\"f\"}]}"))
  show("duplicate key step_id", doc(step = "\"step_id\":7,\"step_id\":1"))
  println("zio-json alone: \"\\\"1\\\"\".fromJson[Int] = " + "\"1\"".fromJson[Int] + ", \"1.0\".fromJson[Int] = " + "1.0".fromJson[Int])
