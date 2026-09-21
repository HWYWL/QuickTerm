// 命令片段面板（从 Index.ets 抽出）
// 表单字段经 @Link 写回父组件；列表为只读 @Prop；增删改/发送/导入导出走回调。
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BTN_SECONDARY, T_ACCENT,
  T_BORDER_SUBTLE, T_BG_ELEVATED, FONT_XS, RAD_XS, BTN_TYPE, SP_M, SP_XL, SP_S } from '../model/Theme';
import { T_INPUT_BG } from '../model/Theme';
import { Snippet } from '../model/Types';
import { DialogShell } from './DialogShell';
import { INPUT_EDGE } from './InputEdge';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

@Component
export struct SnippetsDialog {
  @Link name: string;
  @Link cmd: string;
  @Link editId: string;
  @Link dialogOpacity: number;
  @Prop snippets: Snippet[] = [];
  onAdd: () => void = (): void => {};
  onUpdateEdit: () => void = (): void => {};
  onSend: (command: string) => void = (command: string): void => {};
  onEdit: (id: string) => void = (id: string): void => {};
  onMove: (id: string, dir: number) => void = (id: string, dir: number): void => {};
  onRemove: (id: string) => void = (id: string): void => {};
  onExport: () => void = (): void => {};
  onImport: () => void = (): void => {};
  onClose: () => void = (): void => {};

  private submit(): void {
    if (this.editId.length > 0) {
      this.onUpdateEdit();
    } else {
      this.onAdd();
    }
  }

  build() {
    DialogShell({
      title: '命令片段',
      panelWidth: 420,
      widthRatio: '92%',
      maxHeightRatio: '80%',
      panelFixedHeight: 480,
      panelBase: COL_PANEL,
      // 面板可拖动（原组件自持的 offX/offY + PanGesture 收进外壳）
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body();
      },
    })
  }

  @Builder
  body() {
    // 内联表单：新增 / 编辑（点条目 ✎ 进入编辑）
    Column({ space: SP_S }) {
      TextInput({ text: this.name,
        placeholder: (this.editId.length > 0 ? '编辑中：' : '') + '名称（可选，留空取命令前缀）' })
        .height(34)
        .borderRadius(RAD_XS)
        .backgroundColor(T_INPUT_BG)
        .attributeModifier(INPUT_EDGE)
        .fontColor(COL_FG)
        .placeholderColor(COL_FG_DIM)
        .onChange((v: string): void => {
          this.name = v;
        })
      TextInput({ text: this.cmd, placeholder: '命令内容，如 docker logs -f web' })
        .id('snippet_cmd_input')
        .height(34)
        .borderRadius(RAD_XS)
        .backgroundColor(T_INPUT_BG)
        .attributeModifier(INPUT_EDGE)
        .fontColor(COL_FG)
        .placeholderColor(COL_FG_DIM)
        .onChange((v: string): void => {
          this.cmd = v;
        })
        .onSubmit((): void => {
          this.submit();
        })
      Row({ space: SP_S }) {
        Button(this.editId.length > 0 ? '保存修改' : '保存片段')
          .type(BTN_TYPE)
          .layoutWeight(1)
          .height(30)
          .fontSize(FONT_XS)
          .backgroundColor(COL_ACCENT)
          .fontColor(Color.White)
          .onClick((): void => {
            this.submit();
          })
        if (this.editId.length > 0) {
          Button('取消')
            .type(BTN_TYPE)
            .height(30)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .border({ width: 1, color: COL_BORDER })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.editId = '';
              this.name = '';
              this.cmd = '';
            })
        }
        // 导出/导入（图标对齐快速连接的导出/导入连接）
        Button() {
          SymbolGlyph($r('sys.symbol.upload'))
            .fontSize(14)
            .fontColor([COL_FG])
        }
        .type(BTN_TYPE)
        .height(30)
        .width(40)
        .backgroundColor(T_BTN_SECONDARY)
        .border({ width: 1, color: COL_BORDER })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onExport();
        })
        Button() {
          SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
            .fontSize(14)
            .fontColor([COL_FG])
        }
        .type(BTN_TYPE)
        .height(30)
        .width(40)
        .backgroundColor(T_BTN_SECONDARY)
        .border({ width: 1, color: COL_BORDER })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick((): void => {
          this.onImport();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_M })

    if (this.snippets.length === 0) {
      Text('暂无片段，先在上方添加一条吧')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding(SP_XL)
    } else {
      List() {
        ForEach(this.snippets, (s: Snippet): void => {
          ListItem() {
            Row() {
              Column() {
                Text(s.name)
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                Text(s.command)
                  .fontSize(FONT_XS)
                  .fontColor(COL_FG_DIM)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .margin({ top: 2 })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .onClick((): void => {
                this.onSend(s.command);
              })
              // 编辑（✎ 填充表单）+ 上下排序（▲▼）
              Text('✎')
                .fontSize(13)
                .fontColor(COL_FG_DIM)
                .width(26)
                .height(28)
                .textAlign(TextAlign.Center)
                .onClick((): void => {
                  this.onEdit(s.id);
                })
              Column({ space: 2 }) {
                Text('▲')
                  .fontSize(9)
                  .fontColor(COL_FG_DIM)
                  .width(18)
                  .height(13)
                  .textAlign(TextAlign.Center)
                  .onClick((): void => {
                    this.onMove(s.id, -1);
                  })
                Text('▼')
                  .fontSize(9)
                  .fontColor(COL_FG_DIM)
                  .width(18)
                  .height(13)
                  .textAlign(TextAlign.Center)
                  .onClick((): void => {
                    this.onMove(s.id, 1);
                  })
              }
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(12)
                .fontColor([COL_FG_DIM])
                .width(28)
                .height(28)
                .onClick((): void => {
                  this.onRemove(s.id);
                })
            }
            .width('100%')
            .padding({ top: SP_S, bottom: SP_S, left: SP_M, right: SP_S })
            .border({ width: { bottom: 1 }, color: COL_BORDER })
            .alignItems(VerticalAlign.Center)
          }
        }, (s: Snippet): string => s.id)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
  }
}
