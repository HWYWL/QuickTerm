// 录制文件管理弹窗：扫描沙箱录制目录（含日期子目录），支持预览/重命名/删除/导出。
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { T_BG_PANEL_ALT, T_BG_ELEVATED, T_BORDER_STRONG, T_BORDER_SUBTLE,
  T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_DANGER,
  FS_XS, FS_SM, FS_MD, RADIUS_SM, RADIUS_LG } from '../model/Theme';
import { RecFileEntry } from '../model/RecConfig';

// 预览读入上限：录制文件可能很大，只取前 256 KB 展示
const PREVIEW_BYTES: number = 256 * 1024;

@Component
export struct RecordingDialog {
  // 录制根目录（沙箱绝对路径）与卡片背景（父组件按全局弹窗透明度预算好）
  @Prop recDir: string = '';
  @Prop panelBg: string = '';
  onClose: () => void = (): void => {};

  @State files: RecFileEntry[] = [];
  @State selIndex: number = -1;
  @State preview: string = '';
  @State previewTruncated: boolean = false;
  @State renaming: boolean = false;
  @State renameText: string = '';
  @State confirmClear: boolean = false;
  // 弹窗私有：标题栏拖拽偏移
  @State offX: number = 0;
  @State offY: number = 0;
  private dragStart: number[] = [0, 0];

  aboutToAppear(): void {
    this.refresh();
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  private pad2(v: number): string {
    return v < 10 ? '0' + v : '' + v;
  }

  private formatSize(bytes: number): string {
    if (bytes < 1024) {
      return bytes + ' B';
    }
    if (bytes < 1024 * 1024) {
      return (bytes / 1024).toFixed(1) + ' KB';
    }
    return (bytes / 1024 / 1024).toFixed(1) + ' MB';
  }

  private formatTime(ms: number): string {
    const d = new Date(ms);
    return d.getFullYear() + '-' + this.pad2(d.getMonth() + 1) + '-' + this.pad2(d.getDate())
      + ' ' + this.pad2(d.getHours()) + ':' + this.pad2(d.getMinutes());
  }

  // 递归收集录制目录下的 .log 文件（模板会按 组/会话/日期 建子目录）
  private collect(dir: string, items: RecFileEntry[]): void {
    let names: string[] = [];
    try {
      if (!fs.accessSync(dir)) {
        return;
      }
      names = fs.listFileSync(dir);
    } catch (e) {
      return;
    }
    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      const full = dir + '/' + name;
      let isDir = false;
      let size = 0;
      let mtimeMs = 0;
      try {
        const st = fs.statSync(full);
        isDir = st.isDirectory();
        size = st.size;
        mtimeMs = st.mtime * 1000;
      } catch (e) {
        continue;
      }
      if (isDir) {
        this.collect(full, items);
        continue;
      }
      if (!name.endsWith('.log')) {
        continue;
      }
      const rel = full.startsWith(this.recDir + '/') ? full.substring(this.recDir.length + 1) : name;
      const entry: RecFileEntry = {
        path: full,
        name: name,
        rel: rel,
        size: size,
        sizeText: this.formatSize(size),
        mtime: mtimeMs,
        mtimeText: this.formatTime(mtimeMs),
      };
      items.push(entry);
    }
  }

  private refresh(): void {
    const items: RecFileEntry[] = [];
    this.collect(this.recDir, items);
    items.sort((a: RecFileEntry, b: RecFileEntry): number => b.mtime - a.mtime);
    this.files = items;
    if (items.length === 0) {
      this.selIndex = -1;
      this.preview = '';
      return;
    }
    const keep = this.selIndex >= 0 && this.selIndex < items.length ? this.selIndex : 0;
    this.select(keep);
  }

  // 剥离转义序列：原始字节流录制含大量 CSI/OSC 序列，预览时去掉便于阅读
  private stripAnsi(text: string): string {
    const osc = new RegExp('\\x1b\\][^\\x07\\x1b]*(\\x07|\\x1b\\\\)', 'g');
    const csi = new RegExp('\\x1b\\[[0-9;?]*[ -/]*[@-~]', 'g');
    const ctrl = new RegExp('[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f]', 'g');
    return text.replace(osc, '').replace(csi, '').replace(ctrl, '');
  }

  private select(i: number): void {
    if (i < 0 || i >= this.files.length) {
      return;
    }
    this.selIndex = i;
    this.renaming = false;
    this.preview = '';
    this.previewTruncated = false;
    const entry = this.files[i];
    try {
      const text = fs.readTextSync(entry.path, { offset: 0, length: PREVIEW_BYTES, encoding: 'utf-8' });
      this.previewTruncated = entry.size > PREVIEW_BYTES;
      this.preview = this.stripAnsi(text);
    } catch (e) {
      this.preview = '（无法读取该文件）';
    }
  }

  private doRename(): void {
    if (this.selIndex < 0 || this.selIndex >= this.files.length) {
      return;
    }
    const entry = this.files[this.selIndex];
    let name = this.renameText.trim();
    if (name === '') {
      return;
    }
    if (name.includes('/') || name.includes('\\')) {
      this.toast('文件名不能包含路径分隔符');
      return;
    }
    if (!name.endsWith('.log')) {
      name = name + '.log';
    }
    const dir = entry.path.substring(0, entry.path.lastIndexOf('/'));
    try {
      fs.renameSync(entry.path, dir + '/' + name);
      this.renaming = false;
      this.refresh();
      this.toast('已重命名为 ' + name);
    } catch (e) {
      this.toast('重命名失败');
    }
  }

  private doDelete(): void {
    if (this.selIndex < 0 || this.selIndex >= this.files.length) {
      return;
    }
    const entry = this.files[this.selIndex];
    try {
      fs.unlinkSync(entry.path);
      this.selIndex = -1;
      this.refresh();
      this.toast('已删除 ' + entry.name);
    } catch (e) {
      this.toast('删除失败');
    }
  }

  private doClearAll(): void {
    const list = this.files;
    let ok = 0;
    for (let i = 0; i < list.length; i++) {
      try {
        fs.unlinkSync(list[i].path);
        ok++;
      } catch (e) {
        // 单个文件失败不阻断整体清理
      }
    }
    this.confirmClear = false;
    this.selIndex = -1;
    this.refresh();
    this.toast('已清理 ' + ok + ' 个录制文件');
  }

  private doExport(entry: RecFileEntry): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const savePicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [entry.name];
      savePicker.save(opts).then((uris: Array<string>): void => {
        if (uris.length === 0) {
          return; // 用户取消保存
        }
        const src = fs.openSync(entry.path, fs.OpenMode.READ_ONLY);
        const dst = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.copyFileSync(src.fd, dst.fd);
        fs.closeSync(src.fd);
        fs.closeSync(dst.fd);
        this.toast('已导出 ' + entry.name);
      }).catch((_e: BusinessError): void => {
        this.toast('导出失败');
      });
    } catch (e) {
      this.toast('导出失败');
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 暗色遮罩
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000E6')
        .onClick((): void => {
          this.onClose();
        })

      Column() {
        // ── 标题栏 ──────────────────────────────────────────────────
        Row() {
          Text('录制文件')
            .fontSize(FS_MD + 2)
            .fontWeight(FontWeight.Bold)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          Text('刷新')
            .fontSize(FS_SM)
            .fontColor(T_TEXT_SECONDARY)
            .padding({ left: 10, right: 10, top: 3, bottom: 3 })
            .borderRadius(RADIUS_SM)
            .border({ width: 1, color: T_BORDER_SUBTLE })
            .onClick((): void => {
              this.refresh();
            })
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([T_TEXT_MUTED])
            .width(26)
            .height(26)
            .margin({ left: 10 })
            .onClick((): void => {
              this.onClose();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ bottom: 12 })
        .hoverEffect(HoverEffect.None)
        // 标题栏拖动弹窗（偏移相对居中位置）
        .gesture(PanGesture({ direction: PanDirection.All, distance: 3 })
          .onActionStart((_e: GestureEvent): void => {
            this.dragStart = [this.offX, this.offY];
          })
          .onActionUpdate((e: GestureEvent): void => {
            this.offX = this.dragStart[0] + e.offsetX;
            this.offY = this.dragStart[1] + e.offsetY;
          }))

        // ── 主体：左侧列表 + 右侧预览 ───────────────────────────────
        Row() {
          Column() {
            if (this.files.length === 0) {
              Text('暂无录制文件')
                .fontSize(FS_SM)
                .fontColor(T_TEXT_MUTED)
                .margin({ top: 12 })
            } else {
              List({ space: 2 }) {
                ForEach(this.files, (item: RecFileEntry, index: number) => {
                  ListItem() {
                    Column() {
                      Text(item.name)
                        .fontSize(FS_SM)
                        .fontColor(this.selIndex === index ? T_TEXT_PRIMARY : T_TEXT_SECONDARY)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      Row() {
                        Text(item.mtimeText)
                          .fontSize(FS_XS)
                          .fontColor(T_TEXT_MUTED)
                        Text(item.sizeText)
                          .fontSize(FS_XS)
                          .fontColor(T_TEXT_MUTED)
                          .margin({ left: 8 })
                      }
                      .width('100%')
                      .margin({ top: 2 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .width('100%')
                    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                    .borderRadius(RADIUS_SM)
                    .backgroundColor(this.selIndex === index ? T_BG_ELEVATED : Color.Transparent)
                    .onClick((): void => {
                      this.select(index);
                    })
                  }
                }, (item: RecFileEntry): string => item.path + '|' + item.size + '|' + item.mtime)
              }
              .layoutWeight(1)
              .width('100%')
              .scrollBar(BarState.Auto)
            }
          }
          .width(250)
          .height('100%')
          .padding({ right: 10 })
          .alignItems(HorizontalAlign.Start)

          // 中线：列表与预览之间的竖直分隔
          Divider()
            .vertical(true)
            .height('100%')
            .strokeWidth(1)
            .color(T_BORDER_SUBTLE)
            .margin({ right: 12 })

          // 右侧：操作栏 + 预览
          Column() {
            if (this.selIndex < 0 || this.selIndex >= this.files.length) {
              Text('选择左侧文件查看内容')
                .fontSize(FS_SM)
                .fontColor(T_TEXT_MUTED)
            } else if (this.renaming) {
              Row() {
                TextInput({ text: this.renameText })
                  .layoutWeight(1)
                  .height(32)
                  .fontSize(FS_SM)
                  .backgroundColor(T_BG_PANEL_ALT)
                  .borderRadius(RADIUS_SM)
                  .onChange((v: string): void => {
                    this.renameText = v;
                  })
                Text('确定')
                  .fontSize(FS_SM)
                  .fontColor(T_ACCENT)
                  .margin({ left: 10 })
                  .onClick((): void => {
                    this.doRename();
                  })
                Text('取消')
                  .fontSize(FS_SM)
                  .fontColor(T_TEXT_SECONDARY)
                  .margin({ left: 10 })
                  .onClick((): void => {
                    this.renaming = false;
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            } else {
              Row() {
                Text(this.files[this.selIndex].rel)
                  .fontSize(FS_XS)
                  .fontColor(T_TEXT_MUTED)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('导出')
                  .fontSize(FS_SM)
                  .fontColor(T_ACCENT)
                  .onClick((): void => {
                    this.doExport(this.files[this.selIndex]);
                  })
                Text('重命名')
                  .fontSize(FS_SM)
                  .fontColor(T_TEXT_SECONDARY)
                  .margin({ left: 12 })
                  .onClick((): void => {
                    this.renameText = this.files[this.selIndex].name;
                    this.renaming = true;
                  })
                Text('删除')
                  .fontSize(FS_SM)
                  .fontColor(T_DANGER)
                  .margin({ left: 12 })
                  .onClick((): void => {
                    this.doDelete();
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .margin({ bottom: 8 })

              Scroll() {
                Text(this.preview === '' ? '（空文件）' : this.preview)
                  .fontSize(FS_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .lineHeight(16)
                  .copyOption(CopyOptions.LocalDevice)
                  .width('100%')
              }
              .layoutWeight(1)
              .width('100%')
              .align(Alignment.TopStart)
              .scrollBar(BarState.Auto)

              if (this.previewTruncated) {
                Text('仅预览前 256 KB')
                  .fontSize(FS_XS)
                  .fontColor(T_TEXT_MUTED)
                  .margin({ top: 6 })
              }
            }
          }
          .layoutWeight(1)
          .height('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .width('100%')

        // ── 底部：统计与清空 ────────────────────────────────────────
        Row() {
          Text('共 ' + this.files.length + ' 个文件')
            .fontSize(FS_XS)
            .fontColor(T_TEXT_MUTED)
            .layoutWeight(1)
          if (this.confirmClear) {
            Text('确认清空全部？')
              .fontSize(FS_XS)
              .fontColor(T_DANGER)
            Text('确认')
              .fontSize(FS_XS)
              .fontColor(T_DANGER)
              .margin({ left: 10 })
              .onClick((): void => {
                this.doClearAll();
              })
            Text('取消')
              .fontSize(FS_XS)
              .fontColor(T_TEXT_SECONDARY)
              .margin({ left: 10 })
              .onClick((): void => {
                this.confirmClear = false;
              })
          } else {
            Text('清空全部')
              .fontSize(FS_XS)
              .fontColor(T_DANGER)
              .onClick((): void => {
                this.confirmClear = true;
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: 10 })
      }
      .width(820)
      .height(520)
      .padding(18)
      .backgroundColor(this.panelBg)
      .backdropBlur(24)
      .borderRadius(RADIUS_LG)
      .border({ width: 1, color: T_BORDER_STRONG })
      // 标题栏拖拽偏移（相对居中位置）
      .translate({ x: this.offX, y: this.offY })
    }
    .width('100%')
    .height('100%')
  }
}
