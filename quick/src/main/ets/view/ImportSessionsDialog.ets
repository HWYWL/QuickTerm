// 从其他终端工具导入会话（Xshell / MobaXterm / SecureCRT / WindTerm / FinalShell / Electerm）
//
// 两条边界，改动前先读：
//   1. **沙箱**：Rust 解析器只吃真实路径，而 picker 只给文档 URI。所以这里先把选中内容
//      复制进 `<cacheDir>/qt-import-<uuid>/`，再把目录路径交给 Rust。目录布局是约定，
//      见 core/importer/scan.rs 顶部注释 —— WindTerm 要求 `user.config` 在根、
//      `*.sessions` 在 `sessions/` 子目录（解析器要读 `path.parent().parent()/user.config`）。
//   2. **谁落盘**：这里只解析与预览，一行数据都不写。合并进 SessionStore 由 Index 的
//      applyImportedSessions 负责 —— Rust 侧的 redb 连接表今天没有任何代码读。
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import testNapi from 'libquick.so';
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_SUCCESS, T_WARNING,
  T_DANGER, T_BORDER_SUBTLE, T_INPUT_BG, T_BTN_NEUTRAL, FONT_XS, FONT_S, FONT_M,
  RAD_XS, RAD_S, BTN_TYPE, SP_XS, SP_S, SP_M, DIALOG_W_L } from '../model/Theme';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

/** 一条导入行。字段与 Rust 侧 ImportedRow 一一对应，最终映射成 model/Session.ets 的 Session。 */
export interface ImportedRow {
  name: string;
  proto: string;
  host: string;
  port: number;
  user: string;
  auth: string;
  group: string;
  note: string;
}

interface ImportScanResult {
  sessions?: ImportedRow[];
  warnings?: string[];
  skipped?: number;
  error?: string;
}

interface ImportSource {
  key: string;      // 传给 Rust 的 kind
  label: string;
  hint: string;
  // true = 目录型来源（FinalShell 的 conn 目录、WindTerm 的 userdata），picker 先试目录选择
  folder: boolean;
  suffix: string;   // 单文件来源的后缀过滤；目录型来源为空
}

const IMPORT_SOURCES: ImportSource[] = [
  // FinalShell 走文件模式：真机实测 `fs.listFileSync(<picker 目录 URI>)` 不可用（沙箱只授权
  // 单个文件，不授权目录遍历），而它一份文件就是一个连接，选文件比"先选目录再失败"直接得多。
  { key: 'finalshell', label: 'FinalShell', hint: '选 *_connect_config.json（可多选）', folder: false, suffix: '.json' },
  { key: 'windterm', label: 'WindTerm', hint: '选 userdata 目录（含 user.config 与 sessions/）', folder: true, suffix: '.sessions' },
  { key: 'xshell', label: 'Xshell', hint: '.xts 文件', folder: false, suffix: '.xts' },
  { key: 'mobaxterm', label: 'MobaXterm', hint: '.mxtsessions 文件', folder: false, suffix: '.mxtsessions' },
  { key: 'securecrt', label: 'SecureCRT', hint: '.xml 文件', folder: false, suffix: '.xml' },
  { key: 'electerm', label: 'Electerm', hint: '书签 .json 文件', folder: false, suffix: '.json' },
];

@Component
export struct ImportSessionsDialog {
  // 弹窗面板不透明度（%），由 Index 传入
  @Prop dialogOpacity: number = 30;
  // 已存在会话的 host|user|port 键，用来在预览里标出「将覆盖」
  @Prop existingKeys: string[] = [];
  onCancel: () => void = () => {};
  // 确认导入：把预览到的行交回 Index 合并（覆盖非敏感字段、保留密码与密钥）
  onConfirm: (rows: ImportedRow[]) => void = (_rows: ImportedRow[]) => {};
  // 「QuickTerm JSON」走 Index 既有的导入流程（能带上 Session 全字段与加密密码）
  onQuicktermJson: () => void = () => {};

  @State stage: number = 0;              // 0 = 选来源，1 = 预览
  @State busy: boolean = false;
  @State sourceLabel: string = '';
  @State rows: ImportedRow[] = [];
  @State warnings: string[] = [];
  @State skipped: number = 0;
  @State errorText: string = '';
  @State needPassword: boolean = false;
  @State password: string = '';
  // 需要主密码时保住暂存目录，重试解析不必让用户重选文件
  @State pendingDir: string = '';
  @State pendingKind: string = '';
  // 目录型来源的两种选法：先试目录（能一次拿到 user.config + sessions/），
  // 沙箱列不了目录时提示改多选文件，这里记住用户选的模式
  @State folderMode: boolean = true;
  @State folderUnavailable: boolean = false;
  private lastSource: ImportSource | null = null;

  private uiCtx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  // ── 选择 → 复制 → 解析 ───────────────────────────────────────────────────
  private start(source: ImportSource): void {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.folderUnavailable = false;
    this.sourceLabel = source.label;
    this.lastSource = source;
    this.pickUris(source).then((uris: string[]): void => {
      if (uris.length === 0) {
        this.busy = false; // 用户取消
        return;
      }
      const dir = this.makeTempDir();
      this.copySelection(source, uris, dir);
      this.scanDir(dir, source.key, '');
    }).catch((e: BusinessError): void => {
      this.busy = false;
      // copySelection 抛出的沙箱提示已经是给人看的话，原样显示
      const message = e.message ?? '';
      this.errorText = message.indexOf('目录') >= 0 ? message : ('选择文件失败：' + message);
    });
  }

  private pickUris(source: ImportSource): Promise<string[]> {
    const ctx = this.uiCtx();
    const pk = new picker.DocumentViewPicker(ctx);
    const opts = new picker.DocumentSelectOptions();
    if (source.folder && this.folderMode) {
      // 目录优先：FinalShell 的 conn 与 WindTerm 的 userdata 都是目录形态。
      // FOLDER 模式选不了文件，所以沙箱列不了目录时要靠下面的文件模式兜底。
      opts.selectMode = picker.DocumentSelectMode.FOLDER;
      opts.maxSelectNumber = 1;
      return pk.select(opts);
    }
    opts.fileSuffixFilters = [source.suffix];
    // FinalShell 一份文件一个连接，conn 目录可能有几十个；WindTerm 退化成文件模式时
    // 还要额外带上 user.config。其余来源一次只导一个文件。
    opts.maxSelectNumber = (source.key === 'finalshell' || source.folder) ? 100 : 1;
    return pk.select(opts);
  }

  private makeTempDir(): string {
    const dir = this.uiCtx().cacheDir + '/qt-import-' + Date.now();
    fs.mkdirSync(dir, true);
    return dir;
  }

  /** 按来源把选中内容铺进暂存目录（布局见文件头注释） */
  private copySelection(source: ImportSource, uris: string[], dir: string): void {
    if (!source.folder || !this.folderMode) {
      this.copyFilesByName(source, uris, dir);
      return;
    }
    // 目录模式：列目录后按来源规则摆放
    if (source.key === 'windterm') {
      this.copyWindtermFolder(uris[0], dir);
      return;
    }
    // FinalShell：conn 目录平铺到根
    this.copyTree(uris[0], dir, '');
  }

  /**
   * 文件模式（单文件来源，或目录型来源退化成多选）：按文件名还原布局。
   * WindTerm 的关键是 `user.config` 必须落在根、`*.sessions` 落在 `sessions/` 子目录 ——
   * 解析器读的是 `path.parent().parent()/user.config`，平铺就会拿不到主密码。
   */
  private copyFilesByName(source: ImportSource, uris: string[], dir: string): void {
    const sessionsDir = dir + '/sessions';
    if (source.key === 'windterm') {
      fs.mkdirSync(sessionsDir, true);
    }
    for (const uri of uris) {
      const base = this.baseName(uri);
      if (source.key === 'windterm') {
        if (base === 'user.config') {
          this.copyOne(uri, dir + '/user.config');
        } else {
          this.copyOne(uri, sessionsDir + '/' + base);
        }
      } else {
        this.copyOne(uri, dir + '/' + base);
      }
    }
  }

  /**
   * WindTerm 的 userdata 目录：`user.config` 放根、`sessions/*.sessions` 放子目录。
   * 目录列不出来（沙箱只给 URI、不给目录遍历）时抛一条给人看的提示，
   * 由 UI 切成文件模式 —— FOLDER 模式选不了文件，所以必须换一次 picker。
   */
  private copyWindtermFolder(uri: string, dir: string): void {
    const sessionsDir = dir + '/sessions';
    fs.mkdirSync(sessionsDir, true);
    let names: string[] = [];
    try {
      names = fs.listFileSync(uri);
    } catch (e) {
      this.folderUnavailable = true;
      this.folderMode = false;
      throw new Error('目录内容读不出来（沙箱限制）：请改用多选文件，把 user.config 与 sessions 里的 .sessions 一起选中');
    }
    for (const name of names) {
      if (name === 'user.config') {
        this.copyOne(uri + '/' + name, dir + '/user.config');
      } else if (name === 'sessions') {
        this.copyTree(uri + '/sessions', sessionsDir, '.sessions');
      }
    }
  }

  /** 把目录内容复制到目标目录（`onlySuffix` 非空时只挑该后缀的文件） */
  private copyTree(srcDir: string, dstDir: string, onlySuffix: string): void {
    let names: string[] = [];
    try {
      names = fs.listFileSync(srcDir);
    } catch (e) {
      this.folderUnavailable = true;
      this.folderMode = false;
      throw new Error('目录内容读不出来（沙箱限制）：请改用多选文件，把目录里的文件一次性选中');
    }
    for (const name of names) {
      if (onlySuffix !== '' && !name.toLowerCase().endsWith(onlySuffix)) {
        continue;
      }
      this.copyOne(srcDir + '/' + name, dstDir + '/' + name);
    }
  }

  /**
   * 复制单个文件。**必须走 fd**：picker 给的是 `file://docs/...` 文档 URI，
   * 它不是沙箱路径，`fs.copyFileSync(uri, 沙箱路径)` 会直接 ENOENT。
   * 项目里「导出录制文件」那条路径也是 openSync 两头再按 fd 复制的。
   */
  private copyOne(srcUri: string, dstPath: string): void {
    const src = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
    const dst = fs.openSync(dstPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.copyFileSync(src.fd, dst.fd);
    fs.closeSync(src.fd);
    fs.closeSync(dst.fd);
  }

  private baseName(uri: string): string {
    const cut = Math.max(uri.lastIndexOf('/'), uri.lastIndexOf('\\'));
    return cut >= 0 ? uri.substring(cut + 1) : uri;
  }

  private scanDir(dir: string, kind: string, password: string): void {
    let result: ImportScanResult;
    try {
      const json = testNapi.quickImportScan(dir, kind, password);
      result = JSON.parse(json) as ImportScanResult;
    } catch (e) {
      this.busy = false;
      this.errorText = '解析失败：' + ((e as BusinessError).message ?? '');
      this.cleanup(dir);
      return;
    }

    const error = result.error ?? '';
    if (error !== '' && error.toLowerCase().indexOf('master password') >= 0) {
      // 需要主密码：留着暂存目录，输入后原地重试
      this.busy = false;
      this.needPassword = true;
      this.pendingDir = dir;
      this.pendingKind = kind;
      this.errorText = '';
      return;
    }
    if (error !== '') {
      this.busy = false;
      this.errorText = error;
      this.cleanup(dir);
      return;
    }

    this.rows = result.sessions ?? [];
    this.warnings = result.warnings ?? [];
    this.skipped = result.skipped ?? 0;
    this.needPassword = false;
    this.pendingDir = '';
    this.busy = false;
    this.cleanup(dir);
    if (this.rows.length === 0) {
      this.errorText = '文件解析成功，但没有可导入的会话';
      return;
    }
    this.stage = 1;
  }

  /** 目录读不出来时的出口：换成多选文件再选一次（FOLDER 模式选不了文件，必须重开 picker） */
  private retryWithFiles(): void {
    if (this.lastSource === null || this.busy) {
      return;
    }
    this.folderMode = false;
    this.start(this.lastSource);
  }

  private retryWithPassword(): void {
    if (this.pendingDir === '' || this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.scanDir(this.pendingDir, this.pendingKind, this.password);
  }

  private cleanup(dir: string): void {
    try {
      fs.rmdirSync(dir);
    } catch (e) {
      // 暂存目录留在 cacheDir 里不影响功能，系统空间紧张时会自行清理
    }
  }

  private close(): void {
    if (this.pendingDir !== '') {
      this.cleanup(this.pendingDir);
    }
    this.onCancel();
  }

  // ── 预览辅助 ─────────────────────────────────────────────────────────────
  private keyOf(row: ImportedRow): string {
    return row.host + '|' + row.user + '|' + row.port;
  }

  private willOverwrite(row: ImportedRow): boolean {
    return this.existingKeys.indexOf(this.keyOf(row)) >= 0;
  }

  private overwriteCount(): number {
    let count = 0;
    for (const row of this.rows) {
      if (this.willOverwrite(row)) {
        count++;
      }
    }
    return count;
  }

  build() {
    DialogShell({
      title: '从其他终端导入',
      panelWidth: DIALOG_W_L,
      // 面板高度由内容撑开：列表自己封了 maxHeight，绝不能用 layoutWeight 让它吃掉
      // 剩余空间 —— 真机上 layoutWeight 的列表把底部的「导入 N 个会话」按钮直接挤没了。
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.close();
      },
      content: (): void => {
        this.body()
      },
    })
  }

  @Builder
  body() {
    Column({ space: SP_M }) {
      if (this.stage === 0) {
        this.sourceList()
      } else {
        this.preview()
      }
      this.footer()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  sourceList() {
    Text('导入的会话会并入左侧会话列表；同主机 + 同用户名 + 同端口的会话将被覆盖，密码与密钥保留。')
      .fontSize(FONT_S)
      .fontColor(T_TEXT_MUTED)
      .width('100%')
    Grid() {
      ForEach(IMPORT_SOURCES, (source: ImportSource) => {
        GridItem() {
          Column({ space: 2 }) {
            Text(source.label)
              .fontSize(FONT_M)
              .fontColor(T_TEXT_PRIMARY)
            Text(source.hint)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_MUTED)
              .maxLines(2)
          }
          .width('100%')
          .padding(SP_S)
          .alignItems(HorizontalAlign.Start)
          .borderRadius(RAD_S)
          .backgroundColor(T_INPUT_BG)
          .border({ width: 1, color: T_BORDER_SUBTLE })
          .onClick((): void => {
            this.folderMode = true; // 每次从 tile 进来都先试目录，失败再引导改选文件
            this.start(source);
          })
        }
      }, (source: ImportSource): string => source.key)
      GridItem() {
        Column({ space: 2 }) {
          Text('QuickTerm JSON')
            .fontSize(FONT_M)
            .fontColor(T_ACCENT)
          Text('本应用导出的 .json（含全字段）')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .maxLines(2)
        }
        .width('100%')
        .padding(SP_S)
        .alignItems(HorizontalAlign.Start)
        .borderRadius(RAD_S)
        .backgroundColor(T_INPUT_BG)
        .border({ width: 1, color: T_BORDER_SUBTLE })
        .onClick((): void => {
          this.onQuicktermJson();
        })
      }
    }
    .columnsTemplate('1fr 1fr 1fr')
    .rowsGap(SP_S)
    .columnsGap(SP_S)
    .height(190)
    .width('100%')

    if (this.needPassword) {
      Column({ space: SP_XS }) {
        Text('这份 WindTerm 配置启用了主密码，请输入后重试')
          .fontSize(FONT_S)
          .fontColor(T_WARNING)
        Row({ space: SP_S }) {
          TextInput({ text: this.password, placeholder: 'WindTerm 主密码' })
            .layoutWeight(1)
            .height(34)
            .type(InputType.Password)
            .borderRadius(RAD_XS)
            .backgroundColor(T_INPUT_BG)
            .attributeModifier(INPUT_EDGE)
            .fontColor(T_TEXT_PRIMARY)
            .onChange((v: string): void => {
              this.password = v;
            })
            .onSubmit((_k: EnterKeyType, _e: SubmitEvent): void => {
              this.retryWithPassword();
            })
          Button('重试')
            .type(BTN_TYPE)
            .height(34)
            .backgroundColor(T_ACCENT)
            .fontColor('#FFFFFF')
            .enabled(!this.busy && this.password !== '')
            .onClick((): void => {
              this.retryWithPassword();
            })
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }

    if (this.busy) {
      Row({ space: SP_S }) {
        LoadingProgress().width(16).height(16).color(T_ACCENT)
        Text('正在解析…').fontSize(FONT_S).fontColor(T_TEXT_MUTED)
      }
      .width('100%')
    }

    if (this.errorText !== '') {
      Row({ space: SP_S }) {
        Text(this.errorText)
          .fontSize(FONT_S)
          .fontColor(T_DANGER)
          .layoutWeight(1)
        if (this.folderUnavailable) {
          Button('改选文件')
            .type(BTN_TYPE)
            .height(28)
            .backgroundColor(T_BTN_NEUTRAL)
            .fontColor(T_TEXT_PRIMARY)
            .fontSize(FONT_XS)
            .onClick((): void => {
              this.retryWithFiles();
            })
        }
      }
      .width('100%')
    }
  }

  @Builder
  preview() {
    Row({ space: SP_S }) {
      Text('来源：' + this.sourceLabel)
        .fontSize(FONT_S)
        .fontColor(T_TEXT_SECONDARY)
      Text('解析到 ' + this.rows.length + ' 个会话')
        .fontSize(FONT_S)
        .fontColor(T_SUCCESS)
      if (this.overwriteCount() > 0) {
        Text('其中 ' + this.overwriteCount() + ' 个将覆盖已有会话')
          .fontSize(FONT_S)
          .fontColor(T_WARNING)
      }
      Blank()
      Button('重新选择')
        .type(BTN_TYPE)
        .height(28)
        .backgroundColor(T_BTN_NEUTRAL)
        .fontColor(T_TEXT_SECONDARY)
        .fontSize(FONT_XS)
        .onClick((): void => {
          this.stage = 0;
          this.rows = [];
          this.warnings = [];
          this.errorText = '';
        })
    }
    .width('100%')

    Row() {
      Text('名称').fontSize(FONT_XS).fontColor(T_TEXT_MUTED).layoutWeight(3)
      Text('主机:端口').fontSize(FONT_XS).fontColor(T_TEXT_MUTED).layoutWeight(3)
      Text('用户').fontSize(FONT_XS).fontColor(T_TEXT_MUTED).layoutWeight(2)
      Text('分组').fontSize(FONT_XS).fontColor(T_TEXT_MUTED).layoutWeight(2)
    }
    .width('100%')
    .padding({ left: SP_S, right: SP_S, bottom: SP_XS })
    .border({ width: { bottom: 1 }, color: T_BORDER_SUBTLE })

    List() {
      ForEach(this.rows, (row: ImportedRow) => {
        ListItem() {
          Row() {
            Text(row.name === '' ? (row.host + ':' + row.port) : row.name)
              .fontSize(FONT_XS)
              .fontColor(this.willOverwrite(row) ? T_WARNING : T_TEXT_PRIMARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(3)
            Text(row.host + ':' + row.port)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .maxLines(1)
              .layoutWeight(3)
            Text(row.user === '' ? '-' : row.user)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .maxLines(1)
              .layoutWeight(2)
            Text(row.group === '' ? '-' : row.group)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(2)
          }
          .width('100%')
          .padding({ left: SP_S, right: SP_S, top: 4, bottom: 4 })
        }
      }, (row: ImportedRow, index: number): string => this.keyOf(row) + '#' + index)
    }
    .width('100%')
    // 用 maxHeight 而不是 layoutWeight：面板高度按内容撑开，weight 会让列表吃掉
    // 剩余空间并把底部按钮挤出面板（真机实测「导入」按钮消失）
    .constraintSize({ maxHeight: 340 })
    .scrollBar(BarState.Off)

    if (this.warnings.length > 0) {
      Scroll() {
        Column({ space: 2 }) {
          ForEach(this.warnings, (warning: string, index: number) => {
            Text('· ' + warning)
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_MUTED)
              .width('100%')
          }, (warning: string, index: number): string => index + '_' + warning)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .constraintSize({ maxHeight: 72 })
      .scrollBar(BarState.Off)
    }
  }

  @Builder
  footer() {
    Row({ space: SP_S }) {
      Blank()
      Button('取消')
        .type(BTN_TYPE)
        .height(34)
        .backgroundColor(T_BTN_NEUTRAL)
        .fontColor(T_TEXT_SECONDARY)
        .onClick((): void => {
          this.close();
        })
      if (this.stage === 1) {
        Button('导入 ' + this.rows.length + ' 个会话')
          .type(BTN_TYPE)
          .height(34)
          .backgroundColor(T_ACCENT)
          .fontColor('#FFFFFF')
          .onClick((): void => {
            this.onConfirm(this.rows);
          })
      }
    }
    .width('100%')
  }
}
