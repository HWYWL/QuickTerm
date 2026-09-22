// 录制文件管理弹窗：扫描沙箱录制目录（含日期子目录），支持预览/重命名/删除/导出。
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { T_BG_PANEL_ALT, T_BG_ELEVATED, T_BORDER_SUBTLE,
  T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_TEXT_MUTED, T_ACCENT, T_DANGER,
  FONT_XS, RAD_XS, SP_L, SP_M, SP_S } from '../model/Theme';
import { RecFileEntry } from '../model/RecConfig';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

// 预览读入上限：录制文件可能很大，只取前 256 KB 展示
const PREVIEW_BYTES: number = 256 * 1024;

// 面板尺寸：原实现固定 820×520
const PANEL_W: number = 820;
const PANEL_H: number = 520;

@Component
export struct RecordingDialog {
  // 录制根目录（沙箱绝对路径）
  @Prop recDir: string = '';
  // 弹窗面板不透明度（%），由 Index 传入；底色合成统一交给 DialogShell
  @Prop dialogOpacity: number = 30;
  onClose: () => void = (): void => {};
  /** 回放该录制（时间机器）：由父组件解析时间轴后开回放窗 */
  onReplay: (file: RecFileEntry) => void = (): void => {};

  @State files: RecFileEntry[] = [];
  @State selIndex: number = -1;
  @State preview: string = '';
  @State previewTruncated: boolean = false;
  @State renaming: boolean = false;
  @State renameText: string = '';
  @State confirmClear: boolean = false;
  // 标题栏拖拽偏移已收进 DialogShell（draggable），不再由本组件持有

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
    DialogShell({
      title: '录制文件',
      panelWidth: PANEL_W,
      panelFixedHeight: PANEL_H,
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      headerExtra: (): void => {
        this.headerExtra();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  // 标题栏右侧的刷新按钮（原实现自绘在标题行里）
  @Builder
  headerExtra() {
    Text('刷新')
      .fontSize(FONT_XS)
      .fontColor(T_TEXT_SECONDARY)
      .padding({ left: SP_M, right: SP_M, top: 3, bottom: 3 })
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_SUBTLE })
      .onClick((): void => {
        this.refresh();
      })
  }

  @Builder
  body() {
    Column() {
        // ── 主体：左侧列表 + 右侧预览 ───────────────────────────────
        Row() {
          Column() {
            if (this.files.length === 0) {
              Text('暂无录制文件')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_MUTED)
                .margin({ top: SP_M })
            } else {
              List({ space: 2 }) {
                ForEach(this.files, (item: RecFileEntry, index: number) => {
                  ListItem() {
                    Column() {
                      Text(item.name)
                        .fontSize(FONT_XS)
                        .fontColor(this.selIndex === index ? T_TEXT_PRIMARY : T_TEXT_SECONDARY)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      Row() {
                        Text(item.mtimeText)
                          .fontSize(FONT_XS)
                          .fontColor(T_TEXT_MUTED)
                        Text(item.sizeText)
                          .fontSize(FONT_XS)
                          .fontColor(T_TEXT_MUTED)
                          .margin({ left: SP_S })
                      }
                      .width('100%')
                      .margin({ top: 2 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .width('100%')
                    .padding({ left: SP_S, right: SP_S, top: SP_S, bottom: SP_S })
                    .borderRadius(RAD_XS)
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
          .padding({ right: SP_M })
          .alignItems(HorizontalAlign.Start)

          // 中线：列表与预览之间的竖直分隔
          Divider()
            .vertical(true)
            .height('100%')
            .strokeWidth(1)
            .color(T_BORDER_SUBTLE)
            .margin({ right: SP_M })

          // 右侧：操作栏 + 预览
          Column() {
            if (this.selIndex < 0 || this.selIndex >= this.files.length) {
              Text('选择左侧文件查看内容')
                .fontSize(FONT_XS)
                .fontColor(T_TEXT_MUTED)
            } else if (this.renaming) {
              Row() {
                TextInput({ text: this.renameText })
                  .layoutWeight(1)
                  .height(32)
                  .fontSize(FONT_XS)
                  .backgroundColor(T_BG_PANEL_ALT)
                  .attributeModifier(INPUT_EDGE)
                  .borderRadius(RAD_XS)
                  .onChange((v: string): void => {
                    this.renameText = v;
                  })
                Text('确定')
                  .fontSize(FONT_XS)
                  .fontColor(T_ACCENT)
                  .margin({ left: SP_M })
                  .onClick((): void => {
                    this.doRename();
                  })
                Text('取消')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .margin({ left: SP_M })
                  .onClick((): void => {
                    this.renaming = false;
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            } else {
              Row() {
                Text(this.files[this.selIndex].rel)
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_MUTED)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('回放')
                  .fontSize(FONT_XS)
                  .fontColor(T_ACCENT)
                  .onClick((): void => {
                    this.onReplay(this.files[this.selIndex]);
                  })
                Text('导出')
                  .fontSize(FONT_XS)
                  .fontColor(T_ACCENT)
                  .margin({ left: SP_M })
                  .onClick((): void => {
                    this.doExport(this.files[this.selIndex]);
                  })
                Text('重命名')
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_SECONDARY)
                  .margin({ left: SP_M })
                  .onClick((): void => {
                    this.renameText = this.files[this.selIndex].name;
                    this.renaming = true;
                  })
                Text('删除')
                  .fontSize(FONT_XS)
                  .fontColor(T_DANGER)
                  .margin({ left: SP_M })
                  .onClick((): void => {
                    this.doDelete();
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .margin({ bottom: SP_S })

              Scroll() {
                Text(this.preview === '' ? '（空文件）' : this.preview)
                  .fontSize(FONT_XS)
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
                  .fontSize(FONT_XS)
                  .fontColor(T_TEXT_MUTED)
                  .margin({ top: SP_S })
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
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .layoutWeight(1)
          if (this.confirmClear) {
            Text('确认清空全部？')
              .fontSize(FONT_XS)
              .fontColor(T_DANGER)
            Text('确认')
              .fontSize(FONT_XS)
              .fontColor(T_DANGER)
              .margin({ left: SP_M })
              .onClick((): void => {
                this.doClearAll();
              })
            Text('取消')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .margin({ left: SP_M })
              .onClick((): void => {
                this.confirmClear = false;
              })
          } else {
            Text('清空全部')
              .fontSize(FONT_XS)
              .fontColor(T_DANGER)
              .onClick((): void => {
                this.confirmClear = true;
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: SP_M })
    }
    .width('100%')
    .height('100%')
    .padding({ left: SP_L, right: SP_L, bottom: SP_L, top: SP_M })
  }
}
