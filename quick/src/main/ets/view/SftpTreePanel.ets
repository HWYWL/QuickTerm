/**
 * SFTP 目录树面板：树标题 + 缩进层级列表（展开态 chevron / 当前路径高亮）+ 底部当前路径。
 * 由 pages/Index.ets 的 @Builder treePanel 抽出（MVVM 整改 P4）。
 *
 * nodes 用 @Link 而非 @Prop：V1 的 @Prop 会对数组做深拷贝，目录树会随浏览不断增长。
 * hoveredPath 由本组件写入（悬停行），故同样走 @Link。
 */

import { SftpTreeNode } from '../model/Types';
import { COL_ACCENT, COL_BORDER, COL_FG, COL_FG_DIM, COL_PANEL } from '../model/remote/TerminalColors';
import { FONT_XS, RAD_XS, SP_M, SP_S } from '../model/Theme';

@Component
export struct SftpTreePanel {
  @Link nodes: SftpTreeNode[];
  @Link hoveredPath: string;
  @Prop currentPath: string;
  @Prop treeWidth: number;
  /** true = 吃满侧栏宽度（左栏「文件」页），false = 中部固定宽度（可拖动） */
  @Prop full: boolean;
  /** 树为空时的提示文案 */
  @Prop emptyHint: string;

  onNodeClick: (node: SftpTreeNode) => void = (): void => {};

  build() {
    Column() {
      Text('目录树')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .padding({ left: SP_M, top: SP_S, bottom: SP_S })
      if (this.nodes.length === 0) {
        Text(this.emptyHint)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .padding({ left: SP_M, top: SP_S })
      } else {
        List({ space: 0 }) {
          ForEach(this.nodes, (node: SftpTreeNode) => {
            ListItem() {
              Row() {
                Row().width(node.depth * 16)
                // 根目录 / 不显示折叠三角（对齐用户要求），有子目录时用原生 chevron
                if (node.path !== '/' && node.hasChildren) {
                  SymbolGlyph(node.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                    .fontSize(11)
                    .fontColor([COL_ACCENT])
                    .width(14)
                } else {
                  Row().width(14)
                }
                SymbolGlyph($r('sys.symbol.folder'))
                  .fontSize(12)
                  .fontColor(['#e2c08d'])
                  .margin({ left: 2, right: SP_S })
                Text(node.name)
                  .fontSize(FONT_XS)
                  .fontColor(node.path === this.currentPath ? Color.White : COL_FG)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
              .width('100%')
              .height(28)
              .padding({ left: SP_S, right: SP_S })
              .borderRadius(RAD_XS)
              .backgroundColor(node.path === this.currentPath
                ? '#4a90e233'
                : (this.hoveredPath === node.path ? COL_PANEL : Color.Transparent))
              .hoverEffect(HoverEffect.None)
              .onHover((isHover: boolean): void => {
                this.hoveredPath = isHover ? node.path : '';
              })
              .onClick((): void => {
                this.onNodeClick(node);
              })
            }
          }, (node: SftpTreeNode): string => node.path)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      }
      Row() {
        Text(this.currentPath)
          .fontSize(11)
          .fontColor(COL_FG_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .height(28)
      .padding({ left: SP_M, right: SP_M })
      .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
      .border({ width: { top: 1 }, color: COL_BORDER })
      .alignItems(VerticalAlign.Center)
    }
    .width(this.full ? '100%' : this.treeWidth)
    .height('100%')
    .backgroundColor(Color.Transparent) // 壁纸模式下透出蒙层
    .border({ width: { right: this.full ? 0 : 1 }, color: COL_BORDER })
  }
}
