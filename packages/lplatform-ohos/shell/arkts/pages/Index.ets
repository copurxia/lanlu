import { window, NodeContent } from '@kit.ArkUI';
import { inputMethod } from '@kit.IMEKit';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common, abilityAccessCtrl, PermissionRequestResult, ConfigurationConstant } from '@kit.AbilityKit';
import { componentSnapshot } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { displaySync } from '@kit.ArkGraphics2D';
import { display } from '@kit.ArkUI';
import { pointer } from '@kit.InputKit';
import shell from 'libmain.so';

const DOMAIN = 0x0000;

// System layer lives here (packages/ohos), not in the engine: the window-level
// mouse/keyboard filters need the ArkTS window id + rect, which only this page
// can read (same arrangement as horizon-ohos' shell).
// 键修饰键位掩码（与 LWP_KEY_MODIFIERS_*/SDL_KMOD_* 同值，引擎直接复用）。
class LanluKeyMods {
  private static modPressed(event: KeyEvent, name: string): boolean {
    try {
      if (event.getModifierKeyState !== undefined) {
        return event.getModifierKeyState([name]);
      }
    } catch (eM) {}
    return false;
  }

  static mask(event: KeyEvent): number {
    let m: number = 0;
    if (LanluKeyMods.modPressed(event, 'Shift')) { m = m | 1; }
    if (LanluKeyMods.modPressed(event, 'Ctrl')) { m = m | 64; }
    if (LanluKeyMods.modPressed(event, 'Alt')) { m = m | 256; }
    try {
      if (event.metaKey === 1) { m = m | 1024; }
    } catch (eMeta) {}
    return m;
  }

  // 符号键的基准字符（US 布局；对齐 ngram QPA 的 ohosXComponentQtKeyMap/Shift 映射表）。
  private static symbolBase(k: number): string {
    switch (k) {
      case 2043: return ",";
      case 2044: return ".";
      case 2056: return "`";
      case 2057: return "-";
      case 2058: return "=";
      case 2059: return "[";
      case 2060: return "]";
      case 2061: return "\\";
      case 2062: return ";";
      case 2063: return "'";
      case 2064: return "/";
      case 2065: return "@";
      case 2066: return "+";
      case 2010: return "*";
      case 2011: return "#";
      default: return "";
    }
  }

  // Shift 后的符号字符（与基准键一一对应）。
  private static symbolShifted(k: number): string {
    switch (k) {
      case 2043: return "<";
      case 2044: return ">";
      case 2056: return "~";
      case 2057: return "_";
      case 2058: return "+";
      case 2059: return "{";
      case 2060: return "}";
      case 2061: return "|";
      case 2062: return ":";
      case 2063: return String.fromCharCode(34);
      case 2064: return "?";
      default: return "";
    }
  }

  // 该键产生的文本（输入法没消费的键才会到这里）：按 keyCode + 修饰键算 US 布局字符。
  // 对齐 ngram QPA：OHOS 的 KeyEvent.unicode 常常是 0（只有部分场景填充），不能只依赖它；
  // 之前缺符号表且数字表错位一位（0 打成 1），导致很多符号/数字无法正确输入。
  static text(event: KeyEvent, mods: number): string {
    // Ctrl/Alt/Meta 组合留给快捷键，不产生文本。
    if ((mods & (64 | 256 | 1024)) !== 0) {
      return '';
    }
    const k: number = event.keyCode;
    const shift: boolean = (mods & 1) !== 0;
    if (k >= 2000 && k <= 2009) {                       // 主键盘 0..9（KEY_0 = 2000）
      const digits: string = "0123456789";
      const shifted: string = ")!@#$%^&*(";
      return shift ? shifted.charAt(k - 2000) : digits.charAt(k - 2000);
    }
    if (k >= 2103 && k <= 2112) {                       // 小键盘 0..9
      const numLock: boolean = event.isNumLockOn !== false;
      if (!numLock || shift) {
        return '';
      }
      return String.fromCharCode(48 + (k - 2103));
    }
    if (k >= 2017 && k <= 2042) {                       // A..Z
      const lower: string = "abcdefghijklmnopqrstuvwxyz";
      const c: string = lower.charAt(k - 2017);
      const capsLock: boolean = event.isCapsLockOn === true;
      return (shift !== capsLock) ? c.toUpperCase() : c;
    }
    if (k === 2050) { return " "; }                     // SPACE
    const base: string = LanluKeyMods.symbolBase(k);
    if (base !== '') {
      if (shift) {
        const shifted: string = LanluKeyMods.symbolShifted(k);
        if (shifted !== '') { return shifted; }
      }
      return base;
    }
    // 小键盘运算符。
    if (k === 2113) { return "/"; }
    if (k === 2114) { return "*"; }
    if (k === 2115) { return "-"; }
    if (k === 2116) { return "+"; }
    if (k === 2117) {
      return (event.isNumLockOn !== false && !shift) ? "." : '';
    }
    if (k === 2118) {
      return (event.isNumLockOn !== false && !shift) ? "," : '';
    }
    if (k === 2120) { return "="; }                     // NUMPAD_EQUALS
    if (k === 2121) { return "("; }                     // NUMPAD_LEFT_PAREN
    if (k === 2122) { return ")"; }                     // NUMPAD_RIGHT_PAREN
    if (k === 2834) { return "?"; }                     // QUESTION
    // 兜底：其他键若平台填了可打印 unicode，仍按它输入。
    const u: number = event.unicode ?? 0;
    if (u >= 0x20 && u < 0x10000 && u !== 0x7f) {
      return String.fromCharCode(u);
    }
    return '';
  }
}

// 整窗 XComponent 控制器：surface 尺寸只取 onSurfaceChanged 的 SurfaceRect（单位 px，
// 是 XComponent 真实可绘制区域）。之前用 onSizeChange（单位 vp）当 px 用，1.9 倍缩放下
// 交换链只配到约 1100×733；初始尺寸又取 windowRect（窗口≠组件），评审 W2/W3。
class LanluMainXcController extends XComponentController {
  public lastW: number = 0;
  public lastH: number = 0;
  public surfaceReady: boolean = false;

  onSurfaceCreated(surfaceId: string): void {
    console.info('[LANLU-SHELL] main surface created ' + surfaceId);
  }

  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    const w: number = Math.round(rect.surfaceWidth);
    const h: number = Math.round(rect.surfaceHeight);
    if (w <= 0 || h <= 0 || (w === this.lastW && h === this.lastH)) {
      return;
    }
    this.lastW = w;
    this.lastH = h;
    console.info('[LANLU-SHELL] main surface changed ' + w + 'x' + h + ' px');
    // surface.available 之前的尺寸变化只记录（setMainSurface 会带上最新值）
    if (this.surfaceReady) {
      try { shell.lwpSurfaceChanged(w, h); } catch (e) {}
    }
  }

  onSurfaceDestroyed(surfaceId: string): void {
    console.info('[LANLU-SHELL] main surface destroyed ' + surfaceId);
  }
}

@Entry
@Component
struct Index {
  // Text input: the OHOS SDL backend emits no SDL_EVENT_TEXT_INPUT, so attach
  // the system input method and forward committed text/editing commands to the
  // engine (libmain.so replays them as SDL events the UI layer already handles).
  private imeAttached: boolean = false;
  private imeBusy: boolean = false;
  private winId: number = -1;
  // L 层渲染器上屏自检：一块独立小 XComponent，由 lgpu(wgpu) 清屏 present，
  // 验证 "wgpu → VK_OHOS_surface → 上屏"（不影响 SDL 主表面）。
  private lgpuCtl: XComponentController = new XComponentController();
  @State private lgpuTest: boolean = false;
  // P5 预演：整窗由 lgpu 渲染（LANLU_MAIN_LGPU=1 时启用，SDL 窗口仍在下面但不再 present）
  @State private lgpuMain: boolean = false;
  // 输入链路自检：定时向 L 层事件桥注入合成指针事件（LANLU_PROBE_INPUT=1）
  private inputProbeTimer: number = -1;
  // 窗口控制通道：轮询引擎写下的命令文件并执行（minimize/maximize/restore/close）
  private windowCmdTimer: number = -1;
  private lgpuMainCtl: LanluMainXcController = new LanluMainXcController();
  private exitTimer: number = -1;
  private lwpPumpTimer: number = -1;
  private frameLogTick: number = 0;
  private lwpDialogSerial: number = 0;
  private dialogBusy: boolean = false;
  // vsync：壳用 ArkTS displaySync 的每帧回调回 frame.done（引擎据此配速）
  private vsyncObj: displaySync.DisplaySync | undefined = undefined;
  // 空闲停 vsync：displaySync 降到 10Hz 只是"期望帧率"提示，实测回调仍按 vsync 频率跑，
  // 空闲 CPU 3.7% 基本都花在这个回调上。改成连续 60 拍没有 frame.request 就 stop()，
  // 由 16ms 泵发现请求后再 start()（首帧最多晚一拍，之后满帧配速）。
  private vsyncRunning: boolean = false;
  private vsyncIdleTicks: number = 0;
  // 泵降频：空闲时 16ms -> 33ms。帧请求由泵发现，33ms 只是让"恢复满帧"最多晚 2 帧；
  // 帧配速本身由 vsync 负责，不影响动画期间的帧率。
  private pumpIdleTicks: number = 0;
  private pumpSlow: boolean = false;
  // 平台三键（docs/lwindow-title-buttons-plan.md）：最近一次事件给的矩形（vp）+
  // 已上报引擎的 px 快照（只在变化时上报，避免每 400ms 刷屏）。
  private lastTitleBtnRect: window.TitleButtonRect | undefined = undefined;
  private titleBtnReportedPx: number[] = [-1, -1, -1, -1, -1];
  // 联调：LANLU_PROBE_SHELL_RESIZE=1 时每秒真实改一次窗口尺寸（验 surface.changed 链路）
  private shellResizeTick: number = 0;
  private probeShellResize: boolean = false;
  // 联调：LANLU_PROBE_IDLE_RESUME=1 在启动 6s 后真实改一次窗口尺寸（此时 vsync 已因空闲停掉），
  // 用来验证"引擎重新出帧 -> 泵发现 frame.request -> vsync.start() 恢复配速"这条链路。
  private probeIdleResume: boolean = false;
  private idleResumeDone: boolean = false;
  private idleResumeAt: number = 0;
  private host: common.UIAbilityContext | undefined = undefined;

  // The engine returns when the user closes the window from the app's own
  // title bar; finish the ability so no empty window is left behind.
  private win: window.Window | undefined = undefined;
  // File dialogs: SDL's OpenHarmony backend has no picker, so the request comes
  // here. The engine gets real sandbox paths (copied from the picked uri), which
  // is what its file APIs expect. Save/folder are cancelled for now.

  // Save dialogs: the engine writes to a sandbox path we hand it, then we copy
  // the finished file to the uri the user picked (stability poll, bounded).
  // ── 对话框/抓帧的公共助手（M6 第 3 步重写：文件桥删除时一并被删，这里按调用点重建）──
  private withPickerTimeout<T>(p: Promise<T>, ms: number, tag: string): Promise<T | undefined> {
    return new Promise<T | undefined>((resolve, reject) => {
      let done = false;
      const timer = setTimeout(() => {
        if (done) return;
        done = true;
        console.error('[LANLU-SHELL] picker timeout: ' + tag);
        resolve(undefined);
      }, ms);
      p.then((v: T) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        resolve(v);
      }).catch((e: Error) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        reject(e);
      });
    });
  }

  private snapLog(msg: string): void {
    console.info('[LANLU-SHELL] snap ' + msg);
  }

  private writeWhole(path: string, data: string | ArrayBuffer): void {
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, data);
    fs.closeSync(f);
  }

  private async pickOpenFile(): Promise<void> {
    try {
      const docPicker = new picker.DocumentViewPicker(this.host!);
      const uris = await this.withPickerTimeout(docPicker.select({ maxSelectNumber: 1 }),
        120000, 'open picker');
      if (uris === undefined || uris.length === 0) {
        this.finishDialog('');
        return;
      }
      const paths: string[] = [];
      for (let i = 0; i < uris.length; i++) {
        const dst = this.host!.cacheDir + '/pick-' + Date.now() + '-' + i;
        const src = fs.openSync(uris[i], fs.OpenMode.READ_ONLY);
        const out = fs.openSync(dst, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
        fs.copyFileSync(src.fd, out.fd);
        fs.closeSync(src);
        fs.closeSync(out);
        paths.push(dst);
      }
      this.finishDialog(paths.join('\n'));
    } catch (err) {
      console.error('[LANLU-SHELL] pickOpenFile failed: ' + JSON.stringify(err));
      this.finishDialog('');
    }
  }

  private handleSaveDialog(): Promise<void> {
    // 建议文件名来自引擎（FileDialogs.saveFile 的 defaultLocation，例如档案原文件名）。
    // 只取基名并回退旧默认名，避免把路径分隔符带进系统保存对话框。
    let name = '';
    try {
      const suggested = String(shell.lwpDialogSuggested() || '').trim();
      const base = suggested.replace(/\\/g, '/');
      const cut = base.lastIndexOf('/');
      name = (cut >= 0 ? base.substring(cut + 1) : base).trim();
    } catch (eN) {}
    if (name.length === 0) {
      name = 'lanlu-export-' + Date.now();
    }
    return this.showSaveDialog(name);
  }

  private async showSaveDialog(name: string): Promise<void> {
    try {
      const uris = await this.withPickerTimeout(
        new picker.DocumentViewPicker(this.host!).save({ newFileNames: [name] }),
        120000, 'save picker');
      if (uris === undefined || uris.length === 0) {
        this.finishDialog('');
        return;
      }
      const uri = uris[0];
      const tmp = this.host!.cacheDir + '/' + name + '.part';
      this.finishDialog(tmp);
      this.watchSavedFile(tmp, uri);
    } catch (err) {
      console.error('[LANLU-SHELL] save dialog failed: ' + JSON.stringify(err));
      this.finishDialog('');
    }
  }

  private watchSavedFile(tmp: string, uri: string): void {
    let lastSize = -1;
    let stable = 0;
    let waited = 0;
    const timer = setInterval(() => {
      waited += 400;
      try {
        const st = fs.statSync(tmp);
        if (st === undefined || st === null) return;
        const size = st.size;
        if (size > 0 && size === lastSize) {
          stable++;
        } else {
          stable = 0;
        }
        lastSize = size;
        if (stable >= 2) {
          clearInterval(timer);
          this.copyToUri(tmp, uri);
        }
      } catch (err) {
        // file not created yet
      }
      if (waited > 120000) {
        clearInterval(timer);
      }
    }, 400);
  }

  private copyToUri(tmp: string, uri: string): void {
    try {
      const src = fs.openSync(tmp, fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src);
      fs.closeSync(dst);
      fs.unlinkSync(tmp);
      console.info('[LANLU-SHELL] export saved');
    } catch (err) {
      console.error('[LANLU-SHELL] export copy failed: ' + JSON.stringify(err));
    }
  }


  // Folder downloads: the engine writes into a sandbox staging dir we hand it;
  // once the files stop changing we copy them into the folder the user picked.
  private async handleFolderDialog(): Promise<void> {
    try {
      const uris = await this.withPickerTimeout(
        new picker.DocumentViewPicker(this.host!).select({ selectMode: picker.DocumentSelectMode.FOLDER }),
        120000, 'folder picker');
      if (uris === undefined || uris.length === 0) {
        this.finishDialog('');
        return;
      }
      const stage = this.host!.cacheDir + '/dl-' + Date.now();
      fs.mkdirSync(stage);
      this.finishDialog(stage);
      this.watchFolder(stage, uris[0]);
    } catch (err) {
      console.error('[LANLU-SHELL] folder dialog failed: ' + JSON.stringify(err));
      this.finishDialog('');
    }
  }

  private watchFolder(stage: string, uri: string): void {
    let lastSig = '';
    let idle = 0;
    let waited = 0;
    const timer = setInterval(() => {
      waited += 500;
      try {
        const names = fs.listFileSync(stage);
        let sig = String(names.length) + ':';
        for (let i = 0; i < names.length; i++) {
          const st = fs.statSync(stage + '/' + names[i]);
          sig += names[i] + '=' + st.size + ';';
        }
        if (names.length > 0 && sig === lastSig) {
          idle++;
        } else {
          idle = 0;
        }
        lastSig = sig;
        if (idle >= 6) {
          clearInterval(timer);
          this.copyFolderToUri(stage, uri);
        }
      } catch (err) {
        // staging dir not created yet or file gone
      }
      if (waited > 600000) {
        clearInterval(timer);
      }
    }, 500);
  }

  private copyFolderToUri(stage: string, uri: string): void {
    try {
      const names = fs.listFileSync(stage);
      for (let i = 0; i < names.length; i++) {
        const src = fs.openSync(stage + '/' + names[i], fs.OpenMode.READ_ONLY);
        // Content-folder uris accept a child name; if the provider rejects it we
        // keep the sandbox copy (the download already succeeded, just not moved).
        const dst = fs.openSync(uri + '/' + names[i], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
        fs.copyFileSync(src.fd, dst.fd);
        fs.closeSync(src);
        fs.closeSync(dst);
      }
      console.info('[LANLU-SHELL] folder download moved: ' + String(names.length) + ' file(s)');
    } catch (err) {
      console.error('[LANLU-SHELL] folder copy failed (files kept in sandbox): ' + JSON.stringify(err));
    }
  }

  // ---- 文件桥（引擎侧写请求文件，这里轮询后用系统 picker 完成）----
  // M6 第 3 步：bridgeDialogId 已删除

  private finishDialog(payload: string): void {
    // LWP 请求的对话框：结果经协议回引擎（不再写 filedlg_result.txt）
    if (this.lwpDialogSerial !== 0) {
      const serial = this.lwpDialogSerial;
      this.lwpDialogSerial = 0;
      const ok = payload !== '';
      const paths = ok ? payload.split('\n').join(';') : '';
      try { shell.lwpDialogResult(serial, paths); } catch (e) {}
      try { shell.lwpDialogClear(); } catch (e) {}
      this.dialogBusy = false;
      return;
    }
    // 没有文件桥了：LWP 请求已在上面返回；其余都交给原生回调。
    shell.completeFileDialog(payload);
  }

  // M6 第 3 步：writeBridgeFile / readBridgeFile 已删除（文件桥退役）。

  /** 把协议里的光标形状编号映射成系统 PointerStyle 并应用。 */
  private applyCursorShape(shape: number): void {
    let style: pointer.PointerStyle = pointer.PointerStyle.DEFAULT;
    // PointerStyle 的实际成员名以 SDK 为准（没有 LOADING/EAST_WEST 这类名字）
    if (shape === 1) { style = pointer.PointerStyle.TEXT_CURSOR; }
    else if (shape === 2) { style = pointer.PointerStyle.HAND_POINTING; }
    else if (shape === 3) { style = pointer.PointerStyle.DEFAULT; }
    else if (shape === 4) { style = pointer.PointerStyle.CROSS; }
    else if (shape === 5) { style = pointer.PointerStyle.MOVE; }
    else if (shape === 6) { style = pointer.PointerStyle.CURSOR_FORBID; }
    else if (shape === 7) { style = pointer.PointerStyle.RESIZE_LEFT_RIGHT; }
    else if (shape === 8) { style = pointer.PointerStyle.RESIZE_UP_DOWN; }
    else if (shape === 9) { style = pointer.PointerStyle.NORTH_WEST_SOUTH_EAST; }
    else if (shape === 10) { style = pointer.PointerStyle.NORTH_EAST_SOUTH_WEST; }
    try {
      if (this.winId < 0) { return; }
      pointer.setPointerStyle(this.winId, style).then(() => {
      }).catch((e: Error) => {
        console.warn('[LANLU-SHELL] setPointerStyle 失败: ' + JSON.stringify(e));
      });
      console.info('[LANLU-SHELL] cursor shape ' + shape);
    } catch (e) {
      console.warn('[LANLU-SHELL] setPointerStyle 异常');
    }
  }

  private lastDensity: number = 0;
  private originTick: number = 0;
  // 原生节点轴事件通道（NODE_ON_AXIS + coasting，对齐 QPA）注册成功后，ArkTS onAxisEvent 让位，避免双发。
  private axisNative: boolean = false;
  // ContentSlot 挂载点：原生侧会往里挂一个全尺寸透明 Stack 节点并注册轴/惯性事件
  // （ArkTS 创建的 XComponent 本身不支持 NDK 节点事件注册，见 axis_events.cpp）。
  private axisContent: NodeContent = new NodeContent();
  private axisOverlayBound: boolean = false;

  /** 鼠标滚轮刻度换算（对齐 QPA：angle = clamp(value * -10, ±120)，120 = 1 刻度）。 */
  private mouseWheelTicks(v: number): number {
    let a: number = -v * 10.0;
    if (a > 120.0) { a = 120.0; }
    if (a < -120.0) { a = -120.0; }
    return a / 120.0;
  }

  /** 用 XComponent 自己的屏幕坐标做"内容区原点"。
   *  为什么不用 windowRect：它是启动时的快照，窗口被拖动/改尺寸后会过期，
   *  于是鼠标命中和输入法候选框都会整体偏移（真机实测偏 (144,121) px）。
   *  getRectangleById 的 screenOffset 是 ArkUI 当前的权威屏幕坐标（vp）。 */
  private refreshSurfaceOrigin(): void {
    let d: number = this.lastDensity;
    if (!(d > 0)) {
      d = this.windowDensity();
    }
    // 原生叠加层 + 节点轴事件通道（鼠标滚轮/触摸板/coasting）；节点可能尚未挂载，失败时下次刷新重试。
    if (!this.axisOverlayBound) {
      try {
        this.axisOverlayBound = (shell.createAxisOverlay(this.axisContent) === 0);
      } catch (eAxO) {}
    }
    try {
      this.axisNative = (shell.registerAxisListener(d) === 0);
    } catch (eAxR) {}
    try {
      const info = this.getUIContext().getComponentUtils().getRectangleById('LGPU_Main');
      if (info !== undefined && info.screenOffset !== undefined) {
        // 实测：ComponentInfo.screenOffset 与 windowRect 同单位（**物理 px**），
        // 不能再乘密度（乘了会让原点整体放大 1.9 倍，点击与候选框全部偏移）。
        shell.seedOrigin(info.screenOffset.x, info.screenOffset.y);
        return;
      }
    } catch (e) {}
    // 回退：组件查不到（id 未进树等）时用窗口矩形，至少跟随窗口移动
    try {
      window.getLastWindow(getContext(this)).then((w: window.Window) => {
        const r = w.getWindowProperties().windowRect;
        shell.seedOrigin(r.left, r.top);
      }).catch(() => {});
    } catch (e2) {}
  }

  /**
   * 交互式缩放：输入过滤器线程算出的待应用尺寸（与泵无关，空闲快路径也要处理）。
   *
   * 返回 true 表示本拍真的改了一次窗口尺寸。泵降频必须把"有缩放"当成"有活儿"：
   * 否则拖窗口边缘时尺寸仍按 33ms 一拍应用（30Hz），观感就是"缩放卡顿/兜不住"。
   */
  private applyPendingResize(): boolean {
    try {
      const rz: number[] = shell.lwpTakeResize();
      if (rz !== undefined && rz.length === 2 && this.win !== undefined) {
        this.win.resize(rz[0], rz[1]).then(() => {
        }).catch((e: Error) => {
          console.warn('[LANLU-SHELL] resize 失败: ' + JSON.stringify(e));
        });
        return true;
      }
    } catch (eRz) {}
    return false;
  }

  /** 窗口当前所在显示器的 densityPixels；失败时退回默认显示器，再退回 1.0。 */
  private windowDensity(): number {
    try {
      if (this.win !== undefined) {
        const did: number = this.win.getWindowProperties().displayId ?? -1;
        if (did >= 0) {
          return display.getDisplayByIdSync(did).densityPixels;
        }
      }
    } catch (eD) {}
    try {
      return display.getDefaultDisplaySync().densityPixels;
    } catch (eDd) {
      console.warn('[LANLU-SHELL] 取 densityPixels 失败，按 1.0 处理');
    }
    return 1.0;
  }

  /** 缩放变化（拖到另一块屏 / 改系统缩放）只记录日志、不下发：引擎按 ADR 不做运行时
   *  动态缩放（DesktopApp 的 window.scale 是启动期常量），中途改 scale 会让指针换算、
   *  布局、绘制三处缩放不一致。真正支持前保持启动值。 */
  private refreshDensity(winId: number): void {
    const d: number = this.windowDensity();
    if (d > 0 && Math.abs(d - this.lastDensity) > 0.001) {
      console.warn('[LANLU-SHELL] density changed ' + this.lastDensity + ' -> ' + d +
        ' on win ' + winId + '（运行时缩放未支持，保持启动值）');
      this.lastDensity = d;
    }
  }

  /** 启动 vsync 回调：每帧检查引擎有没有 frame.request，有就回 frame.done。 */
  private startVsync(): void {
    if (this.vsyncObj !== undefined) return;
    // 诊断开关：LANLU_SHELL_NO_VSYNC=1 时不启动 displaySync，用来量"空闲 CPU 里有多少是
    // 每帧回调的固定开销"。只在排障时用（没有 vsync 就没有 frame.done 配速）。
    try {
      if (AppStorage.get<boolean>('lanluNoVsync') === true) {
        console.info('[LANLU-SHELL] vsync disabled by probe');
        return;
      }
    } catch (eV) {}
    try {
      this.vsyncObj = displaySync.create();
      const range: ExpectedFrameRateRange = { expected: 60, min: 30, max: 120 };
      this.vsyncObj.setExpectedFrameRateRange(range);
      let vsyncTicks = 0;
      let vsyncSent = 0;
      this.vsyncObj.on('frame', () => {
        try {
          vsyncTicks++;
          const serial: number = shell.lwpTakeFrameRequest();
          if (serial !== 0) {
            vsyncSent++;
            shell.lwpFrameDone(serial);
            this.vsyncIdleTicks = 0;
          } else {
            this.vsyncIdleTicks++;
            if (this.vsyncIdleTicks >= 60) this.stopVsyncIfIdle();
          }
          if (vsyncTicks % 120 === 0) {
            console.info('[LANLU-SHELL] vsync ticks=' + vsyncTicks + ' frameDone=' + vsyncSent);
          }
        } catch (eF) {}
      });
      this.vsyncObj.start();
      this.vsyncRunning = true;
      this.vsyncIdleTicks = 0;
      console.info('[LANLU-SHELL] vsync started');
    } catch (e) {
      console.error('[LANLU-SHELL] vsync start failed: ' + JSON.stringify(e));
      this.vsyncObj = undefined;
    }
  }

  /** 切泵间隔：空闲 33ms / 活跃 16ms。 */
  private setPumpSlow(slow: boolean): void {
    if (this.lwpPumpTimer === -1 || this.pumpSlow === slow) return;
    this.pumpSlow = slow;
    try {
      clearInterval(this.lwpPumpTimer);
    } catch (e) {}
    this.lwpPumpTimer = -1;
    this.schedulePump();
    console.info('[LANLU-SHELL] pump interval -> ' + (slow ? '33ms(idle)' : '16ms'));
  }

  /** 空闲满 1s 没有帧请求 -> 停 displaySync（回调开销归零）。 */
  private stopVsyncIfIdle(): void {
    if (!this.vsyncRunning || this.vsyncObj === undefined) return;
    try {
      this.vsyncObj.stop();
      this.vsyncRunning = false;
      console.info('[LANLU-SHELL] vsync stopped (idle)');
    } catch (e) {}
  }

  /** 引擎有帧请求时确保 vsync 在跑。 */
  private ensureVsyncRunning(): void {
    this.vsyncIdleTicks = 0;
    if (this.vsyncRunning || this.vsyncObj === undefined) return;
    try {
      this.vsyncObj.start();
      this.vsyncRunning = true;
      console.info('[LANLU-SHELL] vsync resumed');
    } catch (e) {}
  }

  private startLwpWindowPump(): void {
    if (this.lwpPumpTimer !== -1) return;
    this.startVsync();
    try {
      this.probeShellResize = AppStorage.get<boolean>('lanluProbeShellResize') === true;
      this.probeIdleResume = AppStorage.get<boolean>('lanluProbeIdleResume') === true;
      this.idleResumeAt = Date.now() + 6000;
    } catch (eP) {}
    this.schedulePump();
  }

  /** 建泵定时器：空闲 33ms / 活跃 16ms（切换很少发生，重建定时器即可）。 */
  private schedulePump(): void {
    this.lwpPumpTimer = setInterval(() => {
      this.pumpTick();
    }, this.pumpSlow ? 33 : 16);
  }

  /** 每拍：泵引擎请求 + 帧请求处理 + 空闲降频。 */
  private pumpTick(): void {
    let pumped: number = 0;
    try { pumped = shell.lwpWindowPump(); } catch (e) {}
    // vsync 停着时，帧请求只能由泵发现（take 是独占的，和 vsync 回调不冲突）：
    // 少了这段，空闲满 1s 停掉 displaySync 之后引擎的 frame.request 就永远没人应答。
    if (!this.vsyncRunning) {
      try {
        const serial: number = shell.lwpTakeFrameRequest();
        if (serial !== 0) {
          shell.lwpFrameDone(serial);
          this.ensureVsyncRunning();
        }
      } catch (eFr) {}
    }
    // 空闲降频：连续 60 拍没有引擎活儿就把泵间隔 16ms -> 33ms
    if (pumped > 0) {
      this.pumpIdleTicks = 0;
      if (this.pumpSlow) this.setPumpSlow(false);
      // 引擎有活儿就确保配速在跑：交互后紧跟动画（滚动的惯性、过渡）需要 frame.done 配速
      this.ensureVsyncRunning();
    } else {
      this.pumpIdleTicks++;
      if (this.pumpIdleTicks >= 60 && !this.pumpSlow) this.setPumpSlow(true);
    }
    // 原点自愈：窗口被拖动/换屏后 windowRect 会过期，每秒用组件实际屏幕坐标校正一次
    if (++this.originTick % 60 === 0) {
      this.refreshSurfaceOrigin();
    }
    // 空闲快路径（评审 P2）：本拍没有任何引擎请求时，下面十几次 take* NAPI 调用都只会
    // 返回"无"。只保留不经泵的那一项（交互式缩放由输入过滤器线程写入），其余跳过，
    // 主线程每 16ms 的固定开销从 ~20 次 NAPI 降到 2 次。
    // 空闲恢复探针：等到 vsync 已停（>6s）后真实改一次窗口尺寸，看配速能否恢复
    try {
      if (this.probeIdleResume && !this.idleResumeDone && Date.now() >= this.idleResumeAt &&
          this.win !== undefined) {
        this.idleResumeDone = true;
        const w: number = 1500;
        this.win.resize(w, Math.floor(w * 1394 / 2090)).catch(() => {});
        console.info('[LANLU-SHELL] probe idle-resume resize sent');
      }
    } catch (eIR) {}
    if (pumped === 0 && !this.probeShellResize) {
      if (this.applyPendingResize()) {
        // 正在缩放：泵必须回到 16ms（缩放请求是按拍消费的，33ms 会明显卡顿）
        this.pumpIdleTicks = 0;
        if (this.pumpSlow) this.setPumpSlow(false);
        this.ensureVsyncRunning();
      }
      return;
    }
    // 剪贴板（lw_clipboard.set/get，M6 第 2 步：文件桥换成协议）
    try {
      const cs: string = shell.lwpTakeClipboardSet();
      if (cs !== '') {
        const d = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, cs);
        pasteboard.getSystemPasteboard().setData(d)
          .then(() => { console.info('[LANLU-SHELL] clip set ok len=' + cs.length); })
          .catch((e: Error) => { console.error('[LANLU-SHELL] clip set fail ' + e.message); });
      }
    } catch (eCs) {}
    try {
      const cg: number = shell.lwpTakeClipboardGet();
      if (cg !== 0) {
        pasteboard.getSystemPasteboard().getData().then((d: pasteboard.PasteData) => {
          let text = '';
          try { text = d.getPrimaryText() ?? ''; } catch (eT) {}
          try { shell.lwpClipboardText(cg, 'text/plain', text); } catch (eR) {}
        }).catch(() => {
          try { shell.lwpClipboardText(cg, 'text/plain', ''); } catch (eR2) {}
        });
      }
    } catch (eCg) {}
    // 文本输入开关：原生输入法桥自己处理（pump 里 lw_text_input.enable/disable ->
    // lanlu_ime_enable/disable），这里只把 want 状态清掉，避免旧队列残留被误解。
    try { shell.lwpTakeImeWant(); } catch (eImeWant) {}
    // 运行期标题 / 尺寸约束（引擎 window.set_title / set_min_max）
    try {
      const t: string = shell.lwpTakeWindowTitle();
      if (t !== undefined && t.length > 0 && this.win !== undefined) {
        this.win.setWindowTitle(t).then(() => {
          console.info('[LANLU-SHELL] window title -> ' + t);
        }).catch((e: Error) => {
          console.warn('[LANLU-SHELL] setWindowTitle 失败: ' + JSON.stringify(e));
        });
      }
      const lm: number[] = shell.lwpTakeWindowLimits();
      if (lm !== undefined && lm.length === 4 && this.win !== undefined) {
        const lim: window.WindowLimits = {
          minWidth: lm[0] > 0 ? lm[0] : undefined,
          minHeight: lm[1] > 0 ? lm[1] : undefined,
          maxWidth: lm[2] > 0 ? lm[2] : undefined,
          maxHeight: lm[3] > 0 ? lm[3] : undefined,
        };
        this.win.setWindowLimits(lim).then(() => {
          console.info('[LANLU-SHELL] window limits applied');
        }).catch((e: Error) => {
          console.warn('[LANLU-SHELL] setWindowLimits 失败: ' + JSON.stringify(e));
        });
      }
    } catch (eTitle) {}
    // 帧统计（每 ~5s 一次）：证明壳确实在消费 surface.attach 的 serial
    if (this.frameLogTick++ % 300 === 0) {
      try {
        const st: number[] = shell.lwpAttachStats();
        if (st !== undefined && st.length === 3) {
          console.info('[LANLU-SHELL] frames=' + st[0] + ' lastAttachSerial=' + st[1] +
            ' backwards=' + st[2]);
        }
      } catch (eSt) {}
    }
    // 交互式缩放：引擎发 begin_resize 后，壳把指针位移换算成尺寸，这里真正改窗口
    if (this.applyPendingResize()) {
      this.pumpIdleTicks = 0;
      if (this.pumpSlow) this.setPumpSlow(false);
      this.ensureVsyncRunning();
    }
    // 光标形状：引擎请求 -> 系统光标（编号表见文档 §7.5）
    try {
      const shape: number = shell.lwpTakeCursorShape();
      if (shape >= 0) {
        this.applyCursorShape(shape);
      }
    } catch (eCur) {}
    // IME 候选框位置：原生桥（text_input.cpp）在 pump 里直接 NotifyCursorUpdate，
    // 不再经 ArkTS 的 inputMethod 控制器。这里只把待取标记清掉。
    try { shell.lwpTakeImeCursorRect(); } catch (eImeR) {}

    // 联调压测：真实改窗口几何，驱动 ArkUI 的 onSizeChange -> lw_surface.changed
    try {
      if (this.probeShellResize && this.win !== undefined) {
        this.shellResizeTick = (this.shellResizeTick + 1) % 60;   // 60 帧 ≈ 1s
        if (this.shellResizeTick === 0) {
          const w: number = 1200 + (Math.floor(Date.now() / 1000) % 5) * 120;
          this.win.resize(w, Math.floor(w * 1394 / 2090)).catch(() => {});
        }
      }
    } catch (eRs) {}
    // 引擎经协议请求的对话框（计划 §8）：引擎 ready 后由壳弹出系统选择器
    try {
      const kind: number = shell.lwpDialogRequest();
      if (kind !== 0 && !this.dialogBusy && this.lwpDialogSerial === 0) {
        this.lwpDialogSerial = shell.lwpDialogSerial();
        this.dialogBusy = true;
        const run = async (): Promise<void> => {
          let payload = '';
          try {
            if (kind === 2) {
              await this.handleSaveDialog();
            } else {
              await this.pickOpenFile();
            }
          } catch (err) {
            console.error('[LANLU-SHELL] lwp dialog failed: ' + JSON.stringify(err));
            payload = '';
          } finally {
            // handleSaveDialog/pickOpenFile 内部会调 finishDialog('')，走这里的 LWP 回执；
            // 若它们没调（异常路径），这里兜底发一条取消
            if (this.lwpDialogSerial !== 0) {
              try { shell.lwpDialogResult(this.lwpDialogSerial, ''); } catch (e2) {}
              try { shell.lwpDialogClear(); } catch (e3) {}
              this.lwpDialogSerial = 0;
              this.dialogBusy = false;
            }
          }
        };
        run();
      }
    } catch (eLwpD) {}
  }

  // M6 第 3 步：filedlg_req.txt 轮询已删除（对话框只走 lw_dialog.* 与原生回调）。

  private async handleFileDialog(): Promise<void> {
    if (this.dialogBusy) return;
    const kind: number = shell.takeFileDialogRequest();
    if (kind === 0) return;
    this.dialogBusy = true;
    try {
      if (kind === 2) {
        await this.handleSaveDialog();
        return;
      }
      if (kind === 3) {
        await this.handleFolderDialog();
        return;
      }
      if (kind !== 1) {
        this.finishDialog('');
        return;
      }
      const docPicker = new picker.DocumentViewPicker(this.host!);
      const uris = await this.withPickerTimeout(docPicker.select({ maxSelectNumber: 1 }), 120000, 'open picker');
      if (uris === undefined) {
        this.finishDialog('');
        return;
      }
      if (uris === undefined || uris.length === 0) {
        this.finishDialog('');
        return;
      }
      const paths: string[] = [];
      for (let i = 0; i < uris.length; i++) {
        const dst = this.host!.cacheDir + '/pick-' + Date.now() + '-' + i;
        const src = fs.openSync(uris[i], fs.OpenMode.READ_ONLY);
        const out = fs.openSync(dst, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
        fs.copyFileSync(src.fd, out.fd);
        fs.closeSync(src);
        fs.closeSync(out);
        paths.push(dst);
      }
      this.finishDialog(paths.join('\n'));
    } catch (err) {
      console.error('[LANLU-SHELL] file dialog failed: ' + JSON.stringify(err));
      this.finishDialog('');
    } finally {
      this.dialogBusy = false;
    }
  }


  // 剪贴板桥（系统层）：SDL 的 OHOS 剪贴板读取在本机不可用（hasText=true 但取不到内容），
  // 因此由 ArkTS 直接读系统剪贴板并落文件，引擎侧按需读取（见 lwindow 的剪贴板后端）。
  // 剪贴板读取是 user_grant 权限（ohos.permission.READ_PASTEBOARD），需要运行时申请。
  private async ensurePasteboardPermission(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = this.host as common.UIAbilityContext;
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const res: PermissionRequestResult =
        await atManager.requestPermissionsFromUser(ctx, ['ohos.permission.READ_PASTEBOARD']);
      const results: Array<number> = res.authResults;
      console.info('[LANLU-SHELL] pasteboard permission results=' + results.join(','));
    } catch (err) {
      console.error('[LANLU-SHELL] pasteboard permission request failed: ' + JSON.stringify(err));
    }
  }

  // M6 第 2 步：pasteboard 定时读文件（clip_in.txt）已删除。

  private watchExit(host: common.UIAbilityContext): void {
    this.host = host;
    if (this.exitTimer >= 0) return;
    this.exitTimer = setInterval(() => {
      try {
        this.handleFileDialog().catch(() => {});
        // M6 第 2 步：剪贴板已全部走协议，不再定时同步沙箱文件。
        // LWP：引擎经协议请求的窗口状态/关闭/退出（计划 §7.4）
        try {
          if (shell.lwpTakeCaptureRequest() === 1) {
            // 引擎经 lw_test.request_capture 请求抓帧：复用已有的组件快照路径
            const p: string = shell.lwpCapturePath();
            console.info('[LANLU-SHELL] lwp capture -> ' + p);
            // 走已有的 `snapOnce()`（componentSnapshot -> snapshot.rgba/meta）
            try { this.snapOnce(); } catch (eSnap) {}
          }
        } catch (eCap) {}
        try {
          // 平台三键配置（引擎经 lw_window.set_title_buttons 下发）
          try {
            const cfg: number[] = shell.lwpTakeTitleButtons();
            if (cfg.length === 6) {
              this.applyTitleButtonsCfg(cfg);
            }
          } catch (eTb2) {}
          // 矩形变化（事件之外的兜底：最大化/还原后 rect 可能变化）
          try { this.reportTitleButtonRectIfChanged('poll'); } catch (eRb) {}
          const st: number = shell.lwpTakeWindowState();
          if (st !== 0 && this.win !== undefined) {
            try {
              // 注意：本 SDK 的 window.Window 没有 setWindowLayoutMode/WindowLayoutMode，
              // 全屏只能走 setWindowSystemBarEnable + 尺寸，这里先只做最大化/最小化/还原。
              // 互斥分派：此前"先按 st 分派、再无条件 minimize"的写法会让每次
              // maximize/restore 最终都被最小化（2026-11-11 修）。
              if (st === 2) {
                this.win.maximize();
              } else if (st === 1) {
                this.win.restore();
              } else if (st === 8) {
                this.win.minimize();
              } else if (st === 4) {
                this.win.maximize();   // 全屏：OHOS 无 setWindowLayoutMode，最大化近似
              }
            } catch (eSt) {}
          }
        } catch (eL) {}
        try {
          if (shell.lwpTakeCloseRequest() === 1 && this.win !== undefined) {
            this.win.destroyWindow().catch(() => {});
          }
        } catch (eC) {}
        try {
          const code: number = shell.lwpTakeExitCode();
          if (code >= 0 && this.host !== undefined) {
            console.info('[LANLU-SHELL] lwp exit ' + code + ' -> terminateSelf');
            this.host.terminateSelf();
          }
        } catch (eE) {}
        if (shell.takeMinimizeRequest() && this.win !== undefined) {
          // The title bar asked for minimize; only ArkTS can talk to the window.
          this.win.minimize().catch((err: Error) => {
            console.error('[LANLU-SHELL] minimize fail: ' + err.message);
          });
        }
        if (shell.appExited() && this.host !== undefined) {
          clearInterval(this.exitTimer);
          this.exitTimer = -1;
          console.info('[LANLU-SHELL] engine exited -> terminateSelf');
          this.host.terminateSelf();
        }
      } catch (err) {
        // engine not loaded yet
      }
    }, 400);
  }


  aboutToAppear(): void {
    try {
      this.lgpuTest = shell.lgpuWanted() === 1;
      try { this.lgpuMain = shell.lgpuMainWanted() === 1; } catch (eLm) {}
      try { this.startLwpWindowPump(); } catch (eLwpP) {}
      try {
        if (shell.inputProbeWanted() === 1) {
          let step: number = 0;
          // 扫过"卡片悬浮"能命中的区域（逻辑坐标）：种子浏览页的卡片大约在 x 480~1050、
          // y 330~560，扫这里才能看到卡片悬浮层（tag 胶囊底色/封面渐变）的真实观感。
          const sweep: number[][] = [[700, 400], [780, 450], [860, 500], [700, 520]];
          this.inputProbeTimer = setInterval(() => {
            try {
              step = (step + 1) % 4;
              const x = sweep[step][0];
              const y = sweep[step][1];
              // action: 1=down 2=move 3=up（与 L 层事件桥口径一致）
              shell.pushInput(2, x, y, 0);
              if (step === 1) { shell.pushInput(1, x, y, 0); }
              if (step === 3) { shell.pushInput(3, x, y, 0); }
            } catch (eT) {}
          }, 700);
        }
      } catch (eP) {}
    } catch (e0) {}
    // 联调：页面就绪后直接抓一次帧（setTimeout 在本环境不触发，见 R56 观测）
    try {
      console.info('[LANLU-SHELL] snap direct');
      this.snapOnce();
    } catch (eAp) {
      console.info('[LANLU-SHELL] snap direct fail ' + (eAp as Error).message);
    }
    const host = getContext(this) as common.UIAbilityContext;
    this.watchExit(host);
    window.getLastWindow(host)
      .then((w: window.Window) => {
        this.win = w;
        // 去掉系统标题栏（对齐 mihong 的做法：setWindowDecorVisible(false)，不是全屏）。
        // 应用自绘标题栏接管窗口控制；系统装饰一旦存在，窗口矩形会含装饰高度，
        // 窗口级鼠标过滤器换算出的局部坐标也会整体偏移。
        try {
          w.setWindowDecorVisible(false);
          // 自绘顶栏 56vp：系统三键（经 set_title_buttons 打开）的 y 轴跟这个高度走
          try { w.setWindowDecorHeight(56); } catch (eDH) {}
          console.info('[LANLU-SHELL] system window decor hidden');
        } catch (e2) {
          console.error('[LANLU-SHELL] decor hide fail: ' + (e2 as Error).message);
        }
        // 平台三键（docs/lwindow-title-buttons-plan.md）：decor=false 只隐藏标题栏，
        // 三键仍由系统绘制在窗口右上角。矩形以 windowTitleButtonRectChange 事件为准
        // （本机 getTitleButtonRect 返回 0，事件给 140x37vp）；vp→px 后上报引擎做避让。
        try {
          w.on('windowTitleButtonRectChange', (r: window.TitleButtonRect) => {
            this.lastTitleBtnRect = r;
            this.reportTitleButtonRectIfChanged('evt');
          });
          console.info('[LANLU-SHELL] title btn rect listener ok');
        } catch (eTb) {
          console.info('[LANLU-SHELL] title btn rect listener failed: ' + (eTb as Error).message);
        }
        // 系统关闭钮：windowWillClose 拦截回调里把事件转给引擎（等价 xdg_toplevel.close），
        // resolve(false) = 放行系统关闭；引擎按 lw_window.close_request 走既有退出流程。
        try {
          w.on('windowWillClose', () => {
            try {
              shell.lwpSendCloseRequest();
            } catch (eC) {}
            return Promise.resolve(false);
          });
          console.info('[LANLU-SHELL] windowWillClose listener ok');
        } catch (eWc) {
          console.info('[LANLU-SHELL] windowWillClose listener failed: ' + (eWc as Error).message);
        }
        const props = w.getWindowProperties();
        const rect = props.windowRect;
        // Seed the native mouse filter with the real window id and rect
        // origin (rect includes chrome; native self-calibrates continuously).
        const rc: number = shell.startFilter(props.id, rect.left, rect.top);
        console.info('[LANLU-SHELL] startFilter win=' + props.id + ' rect=(' + rect.left + ',' + rect.top + ',' + rect.width + ',' + rect.height + ') rc=' + rc);
        this.winId = props.id;
        // 窗口移动/缩放/最大化：重新种入鼠标过滤器原点（过滤器给的是屏幕坐标），
        // 并把新尺寸作为 configure 下发；缩放比例（跨屏/改系统缩放）一并刷新。
        // 之前原点只在启动时种一次 —— 窗口一拖动，所有点击整体偏移（评审 M1/W4）。
        try {
          w.on('windowRectChange', (opt: window.RectChangeOptions) => {
            try {
              const nr = opt.rect;
              // 先用组件真实屏幕坐标（权威），窗口矩形只作为 configure 的尺寸来源
              this.refreshSurfaceOrigin();
              shell.lwpWindowConfigure(nr.width, nr.height, 1);
              this.refreshDensity(props.id);
            } catch (eRc) {}
          });
          console.info('[LANLU-SHELL] windowRectChange listener ok');
        } catch (eRcL) {
          console.info('[LANLU-SHELL] windowRectChange listener failed: ' + (eRcL as Error).message);
        }
        // LWP（计划 §7）：把窗口创建与初始尺寸告诉引擎；LANLU_LWP 未开时这些调用是空操作。
        try {
          // 系统缩放（如 PC 模式 200%）必须如实上报，否则引擎按 1x 渲染，
          // 内容只铺满左上 1/scale² 区域（第 116 轮真机症状：右侧纯黑）
          // 窗口所在显示器的密度（不是默认显示器：外接屏/扩展屏缩放不同）
          let sysDensity = this.windowDensity();
          this.lastDensity = sysDensity;
          console.info('[LANLU-SHELL] window created density=' + sysDensity);
          shell.lwpWindowCreated(props.id, sysDensity, false);
          shell.lwpWindowConfigure(rect.width, rect.height, 1);
          shell.lwpAppResumed();
          console.info('[LANLU-SHELL] lwp window created id=' + props.id + ' ' + rect.width + 'x' + rect.height);
        } catch (eLwp) {}
        // 窗口几何取证：检查系统装饰是否真的没了（有标题栏时 top 避让区 > 0）。
        try {
          const sysArea = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
          const cutArea = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
          const navArea = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
          const line: string = 'rect=' + rect.left + ',' + rect.top + ',' + rect.width + ',' + rect.height +
            ' sysTop=' + sysArea.topRect.height + ' sysBottom=' + sysArea.bottomRect.height +
            ' cutTop=' + cutArea.topRect.height + ' navBottom=' + navArea.bottomRect.height +
            '\n';
          const f = fs.openSync('/data/storage/el2/base/files/window_info.txt',
            fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          fs.writeSync(f.fd, line);
          fs.closeSync(f);
        } catch (eW0) {}
        // 关窗链路探针（LANLU_PROBE_CLOSE=1）：2 秒后模拟系统关闭钮，
        // 验证 windowWillClose -> lwpSendCloseRequest -> 引擎 close_request -> 退出。
        try {
          if (AppStorage.get<boolean>('lanluProbeClose') === true) {
            let n: number = 0;
            const t = setInterval(() => {
              n = n + 1;
              if (n >= 4) {
                clearInterval(t);
                try {
                  const rc: number = shell.lwpSendCloseRequest();
                  console.info('[LANLU-SHELL] probe close_request sent rc=' + rc);
                } catch (eC) {}
              }
            }, 500);
          }
        } catch (ePc) {}
        // 输入法挂载改由引擎的 lw_text_input.enable 驱动（焦点进入输入框时），
        // 这里只把窗口 id 与"是否弹软键盘"告诉原生桥。
        try {
          const t = deviceInfo.deviceType;
          // 第三个参数是 UI 密度：native 用它把逻辑 vp 的光标矩形换成物理 px
          const dens: number = this.lastDensity > 0 ? this.lastDensity : this.windowDensity();
          shell.imeSetWindow(props.id, t !== '2in1' && t !== 'tablet', dens);
        } catch (eIw) {}
      })
      .catch((e: Error) => {
        console.error('[LANLU-SHELL] getLastWindow fail: ' + e.message);
      });
  }

  // ── 平台三键（docs/lwindow-title-buttons-plan.md）────────────────────────
  // 引擎经 lw_window.set_title_buttons 下发的配置：[visible, side, close_margin,
  // spacing, button_size, color_mode]。OHOS 只支持右上角区域内调 margin/spacing/size
  // （6..22 / 8..24 / 20..40 vp），超范围 clamp；801（非自由窗口设备）时跳过。
  private applyTitleButtonsCfg(cfg: number[]): void {
    if (this.win === undefined) {
      return;
    }
    const visible: number = cfg[0];
    // 三键的垂直位置由"装饰条高度"决定（系统默认约 40vp，而我们自绘顶栏 56vp）；
    // 不对齐时系统三键浮在顶栏上方。setWindowDecorHeight 范围 [37,112] vp，56 = TITLEBAR_HEIGHT。
    // 单独 try：这一步失败（部分设备 801）不能把下面的"显示三键"一起跳过。
    try {
      this.win.setWindowDecorHeight(56);
    } catch (eDH) {
      console.info('[LANLU-SHELL] setWindowDecorHeight failed: ' + (eDH as Error).message);
    }
    try {
      // 装饰条已隐藏：系统三键不渲染（渲染出来也无处安放），统一交给引擎自绘
      this.win.setWindowTitleButtonVisible(false, false, false);
    } catch (eVis) {
      console.info('[LANLU-SHELL] title button visibility failed: ' + (eVis as Error).message);
    }
    const clamp = (v: number, lo: number, hi: number): number => {
      return v < lo ? lo : (v > hi ? hi : v);
    };
    try {
      let mode: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
      if (cfg[5] === 1) {
        mode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
      } else if (cfg[5] === 2) {
        mode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      }
      this.win.setDecorButtonStyle({
        closeButtonRightMargin: clamp(cfg[2], 6, 22),
        spacingBetweenButtons: clamp(cfg[3], 8, 24),
        buttonBackgroundSize: clamp(cfg[4], 20, 40),
        colorMode: mode
      });
      console.info('[LANLU-SHELL] title buttons cfg applied visible=0x' + visible.toString(16)
        + ' mode=' + cfg[5]);
    } catch (eStyle) {
      console.info('[LANLU-SHELL] decor button style failed: ' + (eStyle as Error).message);
    }
    this.reportTitleButtonRectIfChanged('cfg');
  }

  // 三键矩形上报（px）：事件给的 vp → px；只在变化时发，避免每 400ms 刷屏。
  // 本机 getTitleButtonRect 返回 0，因此优先用事件缓存（lastTitleBtnRect）。
  private reportTitleButtonRectIfChanged(src: string): void {
    if (this.win === undefined) {
      return;
    }
    let rect: window.TitleButtonRect | undefined = undefined;
    try {
      const r: window.TitleButtonRect = this.win.getTitleButtonRect();
      if (r.width > 0 && r.height > 0) {
        rect = r;
      }
    } catch (eG) {}
    if (rect === undefined) {
      rect = this.lastTitleBtnRect;
    }
    if (rect === undefined) {
      return;
    }
    const ui = this.getUIContext();
    const rightPx: number = rect.right > 0 ? Math.round(ui.vp2px(rect.right)) : 0;
    const topPx: number = Math.round(ui.vp2px(rect.top));
    const wPx: number = Math.round(ui.vp2px(rect.width));
    const hPx: number = Math.round(ui.vp2px(rect.height));
    // 本应用始终 setWindowDecorVisible(false)（自绘 56vp 顶栏）：系统装饰条不渲染，
    // 平台三键也就画不出来。此时必须报 visible=0，让引擎自绘三键 —— 否则引擎以为
    // "平台会画"，右侧留白 140vp 却谁都画不出按钮（真机表现：右上角空白、无法关窗）。
    const vis: number = 0;
    if (rightPx === this.titleBtnReportedPx[0] && topPx === this.titleBtnReportedPx[1]
      && wPx === this.titleBtnReportedPx[2] && hPx === this.titleBtnReportedPx[3]
      && vis === this.titleBtnReportedPx[4]) {
      return;
    }
    this.titleBtnReportedPx = [rightPx, topPx, wPx, hPx, vis];
    try {
      shell.lwpTitleButtonRect(rightPx, topPx, wPx, hPx, vis);
      console.info('[LANLU-SHELL] title btn rect[' + src + '] vp=' + JSON.stringify(rect)
        + ' px=' + rightPx + ',' + topPx + ' ' + wPx + 'x' + hPx);
    } catch (eR) {
      console.info('[LANLU-SHELL] title btn rect send failed: ' + (eR as Error).message);
    }
  }


  // 联调日志：写入 filesDir/poll_log.txt（hilog 会被限流，文件不受影响）。
  private pollLog(msg: string): void {
    try {
      // 与 clip_* 同一个目录（应用级 files），shell 可直接查看。
      // 注意：不要在定时器回调里用 getContext(this)，可能抛异常被静默吞掉。
      const p: string = '/data/storage/el2/base/files/poll_log.txt';
      const f = fs.openSync(p, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
      fs.writeSync(f.fd, msg + '\n');
      fs.closeSync(f);
    } catch (e) {}
  }

  // 抓帧桥：引擎写 snapshot_req.txt 请求当前页面截图，这里用 componentSnapshot 抓帧后
  // 写成原始 RGBA（snapshot.rgba）+ 尺寸（snapshot.meta），引擎侧做 CPU 高斯模糊。
  // 联调：用 callback 版抓帧并对每种失败打印完整错误对象
  private snapTry(id: string, tag: string): void {
    try {
      this.getUIContext().getComponentSnapshot().get(id, (err: BusinessError, pm: image.PixelMap) => {
        if (err) {
          this.snapLog(tag + ' cb err ' + JSON.stringify(err) + ' code=' + err.code);
          return;
        }
        this.snapLog(tag + ' cb ok');
        try { pm.release(); } catch (e0) {}
      });
    } catch (e1) {
      this.snapLog(tag + ' throw ' + JSON.stringify(e1));
    }
  }

  // 联调：直接抓一次帧（不经过引擎请求文件）
  private snapOnce(): void {
    this.snapLog('once: start');
    this.snapTry('snap_probe_vis', 'vis');
    this.snapTry('snap_probe', 'plain');
    this.snapTry('lanlu_root', 'root');
    try {
      this.getUIContext().getComponentSnapshot().get('snap_probe').then((pm0: image.PixelMap) => {
        this.snapLog('probe ok');
        try { pm0.release(); } catch (eP0) {}
      }).catch((eP: Error) => { this.snapLog('probe fail ' + JSON.stringify(eP)); });
      this.getUIContext().getComponentSnapshot().get('lanlu_root').then((pm: image.PixelMap) => {
        this.snapLog('once: get ok');
        pm.getImageInfo().then((info: image.ImageInfo) => {
          const w: number = info.size.width;
          const h: number = info.size.height;
          this.snapLog('once: info ' + w + 'x' + h);
          const buf = new ArrayBuffer(w * h * 4);
          pm.readPixelsToBuffer(buf).then(() => {
            this.snapLog('once: pixels ' + buf.byteLength);
            try {
              this.writeWhole('/data/storage/el2/base/files/snapshot.meta', w + ' ' + h);
              const f = fs.openSync('/data/storage/el2/base/files/snapshot.rgba',
                fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
              fs.writeSync(f.fd, buf);
              fs.closeSync(f);
              this.snapLog('once: written');
            } catch (eW) { this.snapLog('once: write fail ' + (eW as Error).message); }
            try { pm.release(); } catch (eR) {}
          }).catch((eR2: Error) => { this.snapLog('once: pixels fail ' + eR2.message); });
        }).catch((eI: Error) => { this.snapLog('once: info fail ' + eI.message); });
      }).catch((eG: Error) => { this.snapLog('once: get fail ' + JSON.stringify(eG)); });
    } catch (eS) { this.snapLog('once: throw ' + (eS as Error).message); }
  }

  // 协议可用时文件桥整体停用（计划 §11「已短路」的运行时判据）
  private lwpActive(): boolean {
    try { return shell.lwpEnabled() === 1; } catch (e) { return false; }
  }

  // M6 第 4 步：snapshot_req.txt 轮询已删除（抓帧只走 lw_test.request_capture）。

  build() {
    Row() {
      Column() {
        // P5：SDL 的 XComponent 已移除（L 层窗口 + lgpu 渲染取代它）
        // 抓帧探针：普通组件（不含 XComponent SURFACE），用于验证 componentSnapshot 可用性
        Text('snap-probe').id('snap_probe').width(40).height(20).opacity(0)
        Text('V').id('snap_probe_vis').width(40).height(20).backgroundColor(Color.Red)
      }
      .width('100%')
      if (this.lgpuMain) {
        XComponent({ id: 'LGPU_Main', type: XComponentType.SURFACE, controller: this.lgpuMainCtl })
          // 构造参数里的 id 不进 UI 树（只有 .id() 属性才进），而 getRectangleById 按属性 id 查；
          // 没有它就拿不到组件真实屏幕坐标，鼠标命中与输入法候选框都会偏移。
          .id('LGPU_Main')
          .width('100%')
          .height('100%')
          // 父容器是 Column（纵向排列），不加绝对定位会被排到 SDL XComponent 下方而不可见
          .position({ x: 0, y: 0 })
          .zIndex(9)
          // 滚轮/触摸板 -> lw_input.pointer_axis（窗口鼠标过滤器收不到 AXIS，只能走 ArkUI 事件）
          .onAxisEvent((event: AxisEvent) => {
            try {
              // 原生节点通道已接管（含 coasting 惯性），ArkTS 通道仅作失败兜底。
              if (this.axisNative) { return; }
              const dens: number = this.lastDensity > 0 ? this.lastDensity : 1.0;
              const vy: number = event.getVerticalAxisValue();
              const vx: number = event.getHorizontalAxisValue();
              let pinch: number = 0;
              try {
                if (event.getPinchAxisScaleValue !== undefined) {
                  pinch = event.getPinchAxisScaleValue();
                }
              } catch (eP) {}
              let touchpad: boolean = false;
              try { touchpad = event.sourceTool === SourceTool.TOUCHPAD; } catch (eT) {}
              if (AppStorage.get<boolean>('lanluProbeAxis') === true) {
                try {
                  console.info('[LANLU-AXIS] tool=' + event.sourceTool + ' act=' + event.action +
                    ' vx=' + vx + ' vy=' + vy + ' step=' + event.scrollStep + ' pinch=' + pinch +
                    ' x=' + event.x + ' y=' + event.y + ' dx=' + event.displayX + ' dy=' + event.displayY +
                    ' dens=' + dens);
                  shell.axisProbe(0, event.action, event.sourceTool, vx, vy,
                    event.scrollStep === undefined ? 0 : event.scrollStep, pinch, event.x, event.y, dens);
                } catch (ePr) { console.info('[LANLU-AXIS] probe err=' + ePr); }
              }
              // 双指捏合事件没有滚动分量：与 QPA 一致，不在滚动链路里当 0 轴下发。
              if (Math.abs(vx) < 1e-6 && Math.abs(vy) < 1e-6) { return; }
              // 轴事件自带光标位置（组件内 vp）：先同步指针并校准原点，引擎命中测试
              // 才会用真实光标而不是上一次 motion（触摸板双指滑动时鼠标不动）。
              try {
                const ox: number = (event.displayX - event.x) * dens;
                const oy: number = (event.displayY - event.y) * dens;
                if (ox > 0 || oy > 0) { shell.calibrateOriginFromEvent(ox, oy); }
              } catch (eC) {}
              shell.sendPointerLocal(10, event.x * dens, event.y * dens, 0);
              if (touchpad) {
                // 触摸板：ArkTS AxisEvent 的 vx/vy 单位是 vp（不是物理 px），
                // 按逻辑像素 1:1 映射到引擎滚动（引擎 1 刻度 = 72 逻辑 px），
                // 方向对齐 QPA（取反）。与原生通道 -(px / density) / 72 等价。
                const dy: number = -vy / 72.0;
                const dx: number = -vx / 72.0;
                if (Math.abs(dy) > 0) { shell.lwpSendPointerAxis(dy, 0); }
                if (Math.abs(dx) > 0) { shell.lwpSendPointerAxis(dx, 1); }
              } else {
                // 鼠标滚轮：与 QPA/原生通道同一换算（角度增量 clamp ±120，120 = 1 刻度）
                if (Math.abs(vy) > 0) { shell.lwpSendPointerAxis(this.mouseWheelTicks(vy), 0); }
                if (Math.abs(vx) > 0) { shell.lwpSendPointerAxis(this.mouseWheelTicks(vx), 1); }
              }
            } catch (eAx) {}
          })
          // 输入法不消费的可打印键（数字、部分符号）兜底：OHOS 的键先给输入法，输入法没吃的
          // 才落到获得焦点的组件。PC 上的华为输入法不处理数字键，而 IME 挂着时窗口键盘过滤器
          // 又停发键码（防字母重复）—— 数字两头落空，输入框里打不出来。
          // 与 horizon 同一做法：组件 onKeyEvent 收到的就是输入法放行的键，转成文本发给引擎。
          .focusable(true)
          .defaultFocus(true)
          // 键事件唯一入口（输入法消费的键不会到这里，见 text_input.cpp 的 consumeKeyEvents）。
          // 携带 unicode 文本与修饰键：输入框从文本插入，控件快捷键仍能收到键。
          .focusable(true)
          .defaultFocus(true)
          // 指针：用组件内坐标（vp）× 密度 = 物理 px，不依赖窗口原点；同一个事件里
          // displayX-x 就是组件在屏幕上的起点（vp），顺手校准给输入法候选框。
          .onMouse((e: MouseEvent) => {
            try {
              const dens: number = this.lastDensity > 0 ? this.lastDensity : 1.0;
              const ox: number = (e.displayX - e.x) * dens;
              const oy: number = (e.displayY - e.y) * dens;
              if (ox > 0 || oy > 0) {
                try { shell.calibrateOriginFromEvent(ox, oy); } catch (eC) {}
              }
              let act: number = 10;   // move
              if (e.action === MouseAction.Press) { act = 11; }
              else if (e.action === MouseAction.Release) { act = 12; }
              else if (e.action === MouseAction.Move) { act = 10; }
              let btn: number = 0;
              if (e.button === MouseButton.Right) { btn = 1; }
              else if (e.button === MouseButton.Middle) { btn = 2; }
              shell.sendPointerLocal(act, e.x * dens, e.y * dens, btn);
            } catch (eM) {}
          })
          .onAreaChange((_o: Area, _n: Area) => { this.refreshSurfaceOrigin(); })
          .onFocus(() => { try { shell.setComponentFocused(true); } catch (eF) {} })
          .onBlur(() => { try { shell.setComponentFocused(false); } catch (eB) {} })
          .onKeyEvent((event: KeyEvent) => {
            const down: boolean = event.type === KeyType.Down;
            const mods: number = LanluKeyMods.mask(event);
            const text: string = down ? LanluKeyMods.text(event, mods) : '';
            let rc: number = 0;
            try { rc = shell.sendKeyEvent(event.keyCode, down, text, mods); } catch (eK) {}
            if (rc === 1) {
              event.stopPropagation();
            }
          })
          // 尺寸变化 -> lw_surface.changed：由 LanluMainXcController.onSurfaceChanged（px）上报，
          // 不再用 onSizeChange（vp）。
          .onLoad(() => {
            try {
              const sid: string = this.lgpuMainCtl.getXComponentSurfaceId();
              // 真实像素尺寸取自窗口属性（windowRect 是 px）；getXComponentSurfaceRect 不可用/为 0。
              window.getLastWindow(getContext(this)).then((win: window.Window) => {
                try {
                  const wp: window.WindowProperties = win.getWindowProperties();
                  const r = wp.windowRect;
                  // 优先用 XComponent 自己的 surface 尺寸（px）；拿不到才退回窗口矩形
                  let sw: number = this.lgpuMainCtl.lastW;
                  let sh: number = this.lgpuMainCtl.lastH;
                  if (sw <= 0 || sh <= 0) {
                    try {
                      const sr: SurfaceRect = this.lgpuMainCtl.getXComponentSurfaceRect();
                      sw = Math.round(sr.surfaceWidth);
                      sh = Math.round(sr.surfaceHeight);
                    } catch (eSr) {}
                  }
                  if (sw <= 0 || sh <= 0) {
                    sw = r.width;
                    sh = r.height;
                  }
                  this.lgpuMainCtl.lastW = sw;
                  this.lgpuMainCtl.lastH = sh;
                  shell.setMainSurface(Number(sid), sw, sh);
                  this.lgpuMainCtl.surfaceReady = true;
                  this.refreshSurfaceOrigin();
                  // P5：引擎由壳层启动（不再经 SDL_main）
                  try { shell.startEngine(); } catch (eEn) {}
                  console.info('[LANLU-SHELL] lgpu main surfaceId=' + sid + ' ' + sw + 'x' + sh +
                    ' (windowRect ' + r.width + 'x' + r.height + ')');
                } catch (eW) {}
              }).catch((eP: Error) => {});
            } catch (eM) {}
          })
        // 透明原生叠加层：承载 NODE_ON_AXIS / NODE_ON_COASTING_AXIS_EVENT 节点。
        // ContentSlot 无公共属性，包一层全尺寸 Stack；Transparent 不挡底层 XComponent
        // 的鼠标/键盘/焦点，原生节点自身也设了 HIT_TEST_MODE_TRANSPARENT。
        Stack() {
          ContentSlot(this.axisContent)
        }
        .width('100%')
        .height('100%')
        .position({ x: 0, y: 0 })
        .zIndex(10)
        .hitTestBehavior(HitTestMode.Transparent)
      }
      if (this.lgpuTest) {
        XComponent({ id: 'LGPU_Test', type: XComponentType.SURFACE, controller: this.lgpuCtl })
          .width(240)
          .height(160)
          .position({ x: 8, y: 8 })
          .onLoad(() => {
            try {
              const sid: string = this.lgpuCtl.getXComponentSurfaceId();
              // 先把 surfaceId 公布进进程环境（lwindow 自建窗口要用），再决定谁建 surface
              try {
                shell.stagePng();
              } catch (e0) {}
              try {
                shell.setSurfaceId(Number(sid));
              } catch (e8) {}
              let rc: number = 0;
              try {
                rc = shell.lgpuTest(Number(sid), 240, 160);
              } catch (e9) {}
              let diag: string = '';
              try {
                diag = shell.lgpuLastError();
              } catch (e6) {}
              console.info('[LANLU-SHELL] lgpu test surfaceId=' + sid + ' rc=' + rc + ' diag=' + diag);
              let trc: number = 0;
              let tdiag: string = '';
              try {
                trc = shell.lgpuTextSelftest();
                tdiag = shell.lgpuLastError();
              } catch (e7) {}
              console.info('[LANLU-SHELL] lgpu text selftest rc=' + trc + ' diag=' + tdiag);
            } catch (e5) {
              console.error('[LANLU-SHELL] lgpu test failed: ' + (e5 as Error).message);
            }
          })
      }
    }
    .id('lanlu_root')
    .height('100%')
  }
}
