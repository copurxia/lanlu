package lanlu.contexts.plugin.application

import std.unittest.*
import std.unittest.testmacro.*

@Test
func wasip1ServiceBuildsRunsAndValidatesTemplateTest(): Unit {
    let workDir = "/tmp/lanlu_wasip1_service_test"
    let build = Wasip1PluginService.build(
        Wasip1PluginService.defaultTemplate(),
        #"{"action":"run","pluginType":"Script","oneshotParam":"","params":{}}"#,
        workDir
    )
    @Assert(build.success)
    @Expect(build.error, "")
    @Expect(build.info.namespace, "ai-echo")
    @Expect(build.info.pluginType, "Script")
    @Expect(build.info.version, "1.0.0")
    @Assert(build.wasmSize > 0)
    @Assert(build.moduleExports.toArray().contains("lanlu_plugin_run"))
    @Expect(build.testRunSkipped, false)
    @Assert(build.testRunOk)
    @Assert(build.testRunOutput.contains("hello from WASIP1"))
}

@Test
func wasip1ServiceRejectsBrokenAbiAndInvalidMetadataTest(): Unit {
    let workDir = "/tmp/lanlu_wasip1_service_test"
    let badAbi = Wasip1PluginService.build("(module (memory (export \"memory\") 1))", "", workDir)
    @Assert(!badAbi.success)
    @Assert(badAbi.error.contains("缺少导出"))

    let badWat = Wasip1PluginService.build("(module (func", "", workDir)
    @Assert(!badWat.success)
    @Assert(badWat.error.size > 0)

    let info = Wasip1PluginService.parsePluginInfo(#"{"name":"X","namespace":"../evil","version":"1.0.0","type":"Script"}"#)
    let nsErr = Wasip1PluginService.validatePluginInfo(info)
    @Assert(nsErr.contains("namespace"))
    let badType = Wasip1PluginService.parsePluginInfo(#"{"name":"X","namespace":"ok-ns","version":"1.0.0","type":"Unknown"}"#)
    @Assert(Wasip1PluginService.validatePluginInfo(badType).contains("type"))
    let badVer = Wasip1PluginService.parsePluginInfo(#"{"name":"X","namespace":"ok-ns","version":"v1","type":"Script"}"#)
    @Assert(Wasip1PluginService.validatePluginInfo(badVer).contains("version"))
}

@Test
func wasip1ServiceParsesPluginInfoWrapperAndArraysTest(): Unit {
    let info = Wasip1PluginService.parsePluginInfo(
        #"{"data":{"name":"Wrapped","namespace":"ai-wrap","version":"2.1.0","type":"metadata","description":"d","author":"a","tags":"t1,t2","permissions":["network","tags.list"],"parameters":[{"name":"k","type":"string"}],"pre":["p1"],"after":[]}}"#
    )
    @Expect(info.parseError, "")
    @Expect(info.name, "Wrapped")
    @Expect(info.namespace, "ai-wrap")
    @Expect(info.pluginType, "Metadata")
    @Expect(info.permissionsCsv, "network,tags.list")
    @Expect(info.hasSchema, true)
    @Expect(Wasip1PluginService.validatePluginInfo(info), "")
    @Expect(Wasip1PluginService.isValidVersion("1.2.3-rc.1"), true)
    @Expect(Wasip1PluginService.isValidVersion("1.2"), false)
    @Expect(Wasip1PluginService.isValidNamespace("ai-hello_1"), true)
    @Expect(Wasip1PluginService.isValidNamespace("bad/ns"), false)
}
