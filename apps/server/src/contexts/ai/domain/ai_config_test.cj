package lanlu.contexts.ai.domain

/**
 * AiConfig 归一化逻辑测试（纯函数，不依赖 SystemSettingsService / 数据库）。
 */
@Test
func aiConfigFromValuesDefaultsTest() {
    let cfg = AiConfig.fromValues("", "", "", "", "", "", "", "")
    @Expect(cfg.enabled, false)
    @Expect(cfg.baseUrl, "https://api.openai.com/v1")
    @Expect(cfg.apiKey, "")
    @Expect(cfg.model, "gpt-4o-mini")
    @Expect(cfg.timeoutSeconds, 60)
    @Expect(cfg.maxTokens, 1024)
    @Expect(cfg.maxToolRounds, 16)
    @Expect(!cfg.isConfigured())
    @Expect(cfg.systemPrompt.size > 0)
}

@Test
func aiConfigFromValuesNormalizesTest() {
    let cfg = AiConfig
        .fromValues("TRUE", " https://example.com/v1/// ", " sk-test ", " gpt-4o ", " custom prompt ", "120", "2048", "20")
    @Expect(cfg.enabled, true)
    @Expect(cfg.baseUrl, "https://example.com/v1")
    @Expect(cfg.apiKey, "sk-test")
    @Expect(cfg.model, "gpt-4o")
    @Expect(cfg.systemPrompt, " custom prompt ")
    @Expect(cfg.timeoutSeconds, 120)
    @Expect(cfg.maxTokens, 2048)
    @Expect(cfg.maxToolRounds, 20)
    @Expect(cfg.isConfigured())
}

@Test
func aiConfigFromValuesInvalidNumbersFallbackTest() {
    let cfg = AiConfig.fromValues("1", "http://localhost:8080/v1", "key", "model", "", "abc", "-5", "0")
    @Expect(cfg.enabled, true)
    @Expect(cfg.timeoutSeconds, 60)
    @Expect(cfg.maxTokens, 1024)
    @Expect(cfg.maxToolRounds, 16)
}

@Test
func aiConfigChatCompletionsUrlTest() {
    let base = AiConfig.fromValues("true", "https://api.example.com/v1/", "k", "m", "", "60", "512", "16")
    @Expect(base.chatCompletionsUrl(), "https://api.example.com/v1/chat/completions")

    let full = AiConfig.fromValues("true", "https://api.example.com/v1/chat/completions", "k", "m", "", "60", "512", "16")
    @Expect(full.chatCompletionsUrl(), "https://api.example.com/v1/chat/completions")
}

@Test
func aiConfigNormalizeBaseUrlTest() {
    @Expect(AiConfig.normalizeBaseUrl(""), "https://api.openai.com/v1")
    @Expect(AiConfig.normalizeBaseUrl("   "), "https://api.openai.com/v1")
    @Expect(AiConfig.normalizeBaseUrl("https://a.test/v1/"), "https://a.test/v1")
}

@Test
func aiConfigMaxToolRoundsClampTest() {
    let cfg = AiConfig.fromValues("true", "https://api.example.com/v1", "k", "m", "", "60", "512", "999")
    @Expect(cfg.maxToolRounds, 50)
}
