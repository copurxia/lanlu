package lanlu.contexts.ai.domain

/**
 * 选择卡片解析与工具注册测试：参数校验、选项清洗与 NOT in scheduled registry。
 */
@Test
func aiChoiceParseValidTest() {
    let (choice, error) = AiChoice.parse(
        "{\"question\":\"你想优先看哪个分类？\",\"options\":[{\"label\":\"全部\",\"description\":\"不限分类\"},{\"label\":\"最新\"}]}"
    )
    @Expect(error, "")
    match (choice) {
        case Some(card) =>
            @Expect(card.id.startsWith("choice-"), true)
            @Expect(card.title, "你想优先看哪个分类？")
            @Expect(card.options.size, 2)
            @Expect(card.options[0].label, "全部")
            @Expect(card.options[0].description, "不限分类")
            @Expect(card.options[1].label, "最新")
            @Expect(card.options[1].description, "")
        case None => @Expect(false, true)
    }

    let (stringOptions, err2) = AiChoice.parse(
        "{\"question\":\"排序方式？\",\"options\":[\"按时间\",\"按标题\"]}"
    )
    @Expect(err2, "")
    match (stringOptions) {
        case Some(card) => @Expect(card.options.size, 2)
        case None => @Expect(false, true)
    }

    let (deduped, err3) = AiChoice.parse(
        "{\"title\":\"最多 6 个\",\"options\":[\"A\",\"A\",\"B\",\"C\",\"D\",\"E\",\"F\",\"G\"]}"
    )
    @Expect(err3, "")
    match (deduped) {
        case Some(card) =>
            @Expect(card.title, "最多 6 个")
            @Expect(card.options.size, 6)
            @Expect(card.options[0].label, "A")
            @Expect(card.options[1].label, "B")
        case None => @Expect(false, true)
    }
}

@Test
func aiChoiceParseInvalidTest() {
    let cases = [
        "",
        "{}",
        "{\"question\":\"只有问题\"}",
        "{\"question\":\"唯一选项\",\"options\":[\"A\"]}",
        "{\"question\":\"重复选项\",\"options\":[\"A\",\"A\"]}",
        "{\"question\":\"\",\"options\":[\"A\",\"B\"]}",
        "not-json",
        "[1,2]"
    ]
    for (raw in cases) {
        let (choice, error) = AiChoice.parse(raw)
        @Expect(choice.isNone(), true)
        @Expect(error.size > 0, true)
    }
}

@Test
func aiChoiceToolRegistryTest() {
    let reg = AiToolRegistry.defaultRegistry()
    @Expect(reg.get("lanlu_ask_user").isSome(), true)
    let result = reg.execute(
        "lanlu_ask_user",
        "{\"question\":\"下一步做什么？\",\"options\":[\"继续检索\",\"直接总结\"]}",
        1
    )
    @Expect(result.isError, false)
    @Expect(result.text.contains("选择卡片"), true)
    let invalid = reg.execute("lanlu_ask_user", "{}", 1)
    @Expect(invalid.isError, true)
    @Expect(invalid.text.contains("question"), true)
    @Expect(AiToolRegistry.scheduledRegistry(false).get("lanlu_ask_user").isSome(), false)
    @Expect(AiToolRegistry.scheduledRegistry(true).get("lanlu_ask_user").isSome(), false)
}
