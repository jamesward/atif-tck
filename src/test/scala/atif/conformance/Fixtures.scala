package atif.conformance

object Fixtures:

    def caps(
        profiles: List[String] = List("core"),
        interpretations: Map[String, String] = Map.empty,
        reportsRuleIds: Boolean = true
    ): Capabilities =
        Capabilities("test", "0", None, List("1.8"), List("consumer"), List("validate"), profiles, reportsRuleIds, interpretations)

    def kase(
        expect: Option[Expect] = Some(Expect(valid = true)),
        profiles: List[String] = List("core"),
        assumes: Map[String, String] = Map.empty,
        version: Option[String] = Some("1.8")
    ): Case =
        Case(
            id = "c",
            input = "c.json",
            status = if expect.isEmpty then CaseStatus.Candidate else CaseStatus.Verified,
            version = version,
            profiles = profiles,
            assumes = assumes,
            expect = expect,
            adjudication = None,
            notes = None
        )

    def loaded(c: Case): LoadedCase = LoadedCase(c, "manifest.json", "/cases/c.json")

    def result(valid: Boolean, rules: List[String] = Nil): ValidateResult =
        ValidateResult(valid, rules.map(r => Violation(Some(r), None, r)), Nil)

end Fixtures
