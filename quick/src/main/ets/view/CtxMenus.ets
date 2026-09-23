// 右键菜单组件（从 Index.ets 抽出）
// 菜单在打开瞬间位置/目标即已确定，故位置与面板底色由父组件计算后传入普通属性；
// 所有动作走回调，实现留在父组件。
import { T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_BORDER_STRONG, T_BORDER_SUBTLE, T_ACCENT,
  T_DANGER, T_BG_PANEL, FONT_XS, FONT_S, RAD_XS, SP_M, SP_S } from '../model/Theme';
import { AiCustomAction } from '../model/ai/AiTypes';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_SECONDARY as COL_FG_DIM,
  T_DANGER as COL_RED, T_BORDER_SUBTLE as COL_BORDER,
  T_BG_PANEL as COL_PANEL } from '../model/Theme';

@Component
export struct TermCtxMenu {
  menuX: number = 0;
  menuY: number = 0;
  openedAt: number = 0;   // 打开时刻，用于 350ms 防误关
  panelBg: string = '';
  hasSelection: boolean = false; // 是否有划选（决定"复制选区"项）
  onClose: () => void = (): void => {};
  onPaste: () => void = (): void => {};
  onCopy: () => void = (): void => {};
  onSearch: () => void = (): void => {};
  onClear: () => void = (): void => {};
  onClearAll: () => void = (): void => {};
  // 会话录制：recording 决定显示"开始录制"还是"停止录制"
  recording: boolean = false;
  onToggleRecord: () => void = (): void => {};
  // 连接诊断面板（连接信息 + 延迟实测 + ssh-diag.log 尾部）
  onOpenDiagnostics: () => void = (): void => {};
  // 输出表格化：把最近一段 ls -l / df -h / docker ps / kubectl get 的输出摆成可排序/可导出的表
  onOpenTable: () => void = (): void => {};
  // （原有 guardOn / onToggleGuard 两个入参随「危险命令防护」菜单项一并撤掉：
  //   该开关现在只在插件中心「危险规则」里调整）
  // 导出录制文件（沙箱内 rec_*.log）到用户指定位置
  onExportRecord: () => void = (): void => {};
  // 打开录制文件管理面板（浏览 / 预览 / 重命名 / 删除 / 导出）
  onOpenRecManager: () => void = (): void => {};
  onExportLog: () => void = (): void => {};
  // AI 助手：aiEnabled 决定整个分组是否出现；「AI 问答」不依赖选区，
  // 预设动作（列表来自 设置 → AI 助手 的终端动作）仅在选中文本时才有意义。
  aiEnabled: boolean = false;
  aiActions: AiCustomAction[] = [];
  onAiAction: (actionId: string) => void = (_id: string): void => {};
  onAiChat: () => void = (): void => {};

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 遮罩：点击关闭
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          // 防误关：右键/长按打开菜单后，同一次操作的合成事件 350ms 内忽略
          if (Date.now() - this.openedAt < 350) {
            return;
            }
          this.onClose();
        })
      Column() {
        Row() {
          SymbolGlyph($r('sys.symbol.text_clipboard'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('粘贴')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          this.onPaste();
        })
        if (this.hasSelection) {
          Row() {
            SymbolGlyph($r('sys.symbol.plus_square_on_square'))
              .fontSize(FONT_XS)
              .fontColor([T_TEXT_SECONDARY])
              .width(24)
            Text('复制选区')
              .fontSize(FONT_S)
              .fontColor(T_TEXT_PRIMARY)
              .layoutWeight(1)
            }
          .width('100%')
          .height(38)
          .padding({ left: SP_M, right: SP_M })
          .borderRadius(RAD_XS)
          .onClick((): void => {
            this.onClose();
            this.onCopy();
          })
          }
        if (this.aiEnabled) {
          Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
          // 不依赖选区：选中内容一概没有时也能直接开问答面板
          Row() {
            Text('AI')
              .fontSize(FONT_XS)
              .fontColor(T_ACCENT)
              .width(24)
            Text('AI 问答')
              .fontSize(FONT_S)
              .fontColor(T_TEXT_PRIMARY)
              .layoutWeight(1)
            }
          .width('100%')
          .height(38)
          .padding({ left: SP_M, right: SP_M })
          .borderRadius(RAD_XS)
          .onClick((): void => {
            this.onClose();
            // 延迟触发：避开菜单遮罩的合成事件，确保结果面板正常弹出
            setTimeout((): void => {
              this.onAiChat();
            }, 150);
          })
        }
        if (this.hasSelection && this.aiEnabled && this.aiActions.length > 0) {
          ForEach(this.aiActions, (a: AiCustomAction) => {
            Row() {
              Text('AI')
                .fontSize(FONT_XS)
                .fontColor(T_ACCENT)
                .width(24)
              Text(a.name)
                .fontSize(FONT_S)
                .fontColor(T_TEXT_PRIMARY)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            .width('100%')
            .height(38)
            .padding({ left: SP_M, right: SP_M })
            .borderRadius(RAD_XS)
            .onClick((): void => {
              const id = a.id;
              this.onClose();
              // 延迟触发：避开菜单遮罩的合成事件，确保结果面板正常弹出
              setTimeout((): void => {
                this.onAiAction(id);
              }, 150);
            })
          }, (a: AiCustomAction): string => a.id)
        }
        Row() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('查找')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          // 延迟打开：同一次点击的合成事件可能落在菜单遮罩上导致其立即关闭
          setTimeout((): void => {
            this.onSearch();
          }, 150);
        })
        Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
        Row() {
          SymbolGlyph(this.recording ? $r('sys.symbol.stop_circle') : $r('sys.symbol.record_circle'))
            .fontSize(FONT_XS)
            .fontColor([this.recording ? T_DANGER : T_TEXT_SECONDARY])
            .width(24)
          Text(this.recording ? '停止录制' : '开始录制')
            .fontSize(FONT_S)
            .fontColor(this.recording ? T_DANGER : T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          this.onToggleRecord();
        })
        Row() {
          SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('导出录制')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          // 延迟触发：避开菜单遮罩的合成事件，确保文件选择器正常弹出
          setTimeout((): void => {
            this.onExportRecord();
          }, 150);
        })
        Row() {
          SymbolGlyph($r('sys.symbol.folder'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('录制文件')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          // 延迟触发：同一次点击的合成事件会让新弹窗立即被遮罩关闭
          setTimeout((): void => {
            this.onOpenRecManager();
          }, 150);
        })
        Row() {
          SymbolGlyph($r('sys.symbol.doc_text'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('导出日志')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          // 延迟触发：避开菜单遮罩的合成事件，确保文件选择器正常弹出
          setTimeout((): void => {
            this.onExportLog();
          }, 150);
        })
        Row() {
          // 用项目里已在用的符号名：符号名写错会在编译期报资源找不到
          SymbolGlyph($r('sys.symbol.info_circle'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('连接诊断')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          // 延迟触发：避开菜单遮罩的合成事件，确保面板正常弹出
          setTimeout((): void => {
            this.onOpenDiagnostics();
          }, 150);
        })
        Row() {
          SymbolGlyph($r('sys.symbol.rectangle_grid_1x2'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('表格视图')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          // 延迟触发：避开菜单遮罩的合成事件（与诊断/导出同一约定）
          setTimeout((): void => {
            this.onOpenTable();
          }, 150);
        })
        // 这里原有「危险命令防护：开/关」一项，已撤掉：该开关现在只在插件中心
        //「危险规则」里调整（插件那一拨总开关 + 逐条规则）。两个入口并存时，
        // 菜单文案与插件状态要靠同步代码维持一致，是纯粹的维护负担；
        // 打开「危险规则」还能顺手逐条开关、调档位，本来也更好用。
        Divider().color(T_BORDER_SUBTLE).margin({ top: 3, bottom: 3 })
        Row() {
          SymbolGlyph($r('sys.symbol.eraser_line'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('清屏')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          this.onClear();
        })
        Row() {
          SymbolGlyph($r('sys.symbol.trash'))
            .fontSize(FONT_XS)
            .fontColor([T_TEXT_SECONDARY])
            .width(24)
          Text('全部清除')
            .fontSize(FONT_S)
            .fontColor(T_TEXT_PRIMARY)
            .layoutWeight(1)
          }
        .width('100%')
        .height(38)
        .padding({ left: SP_M, right: SP_M })
        .borderRadius(RAD_XS)
        .onClick((): void => {
          this.onClose();
          this.onClearAll();
        })
      }
      .width(130)
      .padding(SP_S)
      .backgroundColor(this.panelBg)
      .backdropBlur(24)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      .position({ x: this.menuX, y: this.menuY })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000E6')
  }

}

@Component
export struct TabCtxMenu {
  menuX: number = 0;
  menuY: number = 0;
  openedAt: number = 0;
  panelBg: string = '';
  tabId: string = '';
  onClose: () => void = (): void => {};
  onCloseTab: (id: string) => void = (): void => {};
  onDuplicateTab: (id: string) => void = (): void => {};
  onCloseOthers: (id: string) => void = (): void => {};
  onCloseRight: (id: string) => void = (): void => {};
  onCloseAll: () => void = (): void => {};

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .onClick((): void => {
          // 防误关：打开菜单的同一次合成点击不立即关闭
          if (Date.now() - this.openedAt < 350) {
            return;
            }
          this.onClose();
        })
      Column() {
        Text('复制连接')
          .fontSize(FONT_S)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(36)
          .padding({ left: SP_M })
          .borderRadius(RAD_XS)
          .onClick((): void => {
            this.onDuplicateTab(this.tabId);
            this.onClose();
          })
        Divider().color(T_BORDER_SUBTLE).margin({ top: 2, bottom: 2 })
        Text('关闭')
          .fontSize(FONT_S)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(36)
          .padding({ left: SP_M })
          .borderRadius(RAD_XS)
          .onClick((): void => {
            const id = this.tabId;
            this.onClose();
            this.onCloseTab(id);
          })
        Text('关闭其他')
          .fontSize(FONT_S)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(36)
          .padding({ left: SP_M })
          .borderRadius(RAD_XS)
          .onClick((): void => {
            const id = this.tabId;
            this.onClose();
            this.onCloseOthers(id);
          })
        Text('关闭右侧标签')
          .fontSize(FONT_S)
          .fontColor(T_TEXT_PRIMARY)
          .width('100%')
          .height(36)
          .padding({ left: SP_M })
          .borderRadius(RAD_XS)
          .onClick((): void => {
            const id = this.tabId;
            this.onClose();
            this.onCloseRight(id);
          })
        Divider().color(T_BORDER_SUBTLE).margin({ top: 2, bottom: 2 })
        Text('关闭全部')
          .fontSize(FONT_S)
          .fontColor(T_DANGER)
          .width('100%')
          .height(36)
          .padding({ left: SP_M })
          .borderRadius(RAD_XS)
          .onClick((): void => {
            this.onClose();
            this.onCloseAll();
          })
      }
      .width(180)
      .padding(SP_S)
      // 底色由父组件按「弹窗不透明度」设置注入，与终端菜单保持一致（此前误用 T_BG_PANEL 写死）
      .backgroundColor(this.panelBg)
      .backdropBlur(24)
      .borderRadius(RAD_XS)
      .border({ width: 1, color: T_BORDER_STRONG })
      // 跟随触发标签弹出（位置由父组件按标签矩形换算后传入）
      .position({ x: this.menuX, y: this.menuY })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#00000001')
  }
}
