package lanlu_client_next.ui

import cui.*
import lanlu_client_next.app.*

// 根路由：按 model.page 切页（无路由框架，状态驱动）。
public func appRoot(model: AppModel): Unit {
    match (model.page.value) {
        case Page.Login => loginView(model)
        case Page.Library => libraryView(model)
        case Page.Shelf => shelfView(model)
        case Page.Source => sourceView(model)
        case Page.Detail(_) => detailView(model)
        case Page.Tank(_) => tankView(model)
        case Page.Reader(_, _) => readerView(model)
        case Page.Settings => settingsView(model)
    }
}

// 完整应用外壳（顶栏 + 当前页面 + 抽屉/弹层）：main.cj 与 UI 自动化共用同一棵视图树。
// 无窗口回调的版本（测试/无头环境），窗口控制按钮为空操作。
public func appShell(model: AppModel, viewportWidth: Float32): Unit {
    appShellWith(model, viewportWidth, {=> ()}, {=> ()})
}

public func appShellWith(model: AppModel, viewportWidth: Float32, minimize: () -> Unit, maximize: () -> Unit): Unit {
    ZStack {
        match (model.page.value) {
            case Page.Reader(_, _) => ZStack {
                readerView(model)
                readerTopBarChromeShell(model, minimize: minimize, maximize: maximize)
            }.alignment(Alignment.TopLeading)
            case _ => VStack {
                titleBarShell(model, Int32(viewportWidth), minimize: minimize, maximize: maximize)
                appRoot(model)
            }.spacing(0.0)
        }
        PageTransition(model)
        uploadDrawerShell(model)
        metadataEditOverlay(model)
        cardDeleteConfirmModal(model)
        assistantOverlay(model)
        ThemeRipple(model)
        ToastLayer(model.toaster)
    }
}
