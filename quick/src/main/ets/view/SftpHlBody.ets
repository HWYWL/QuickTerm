/**
 * 内置文本编辑器的高亮内容体（覆盖在 TextArea 下方，保证高亮文字与输入光标同行同位）。
 * 由 pages/Index.ets 的 @Builder sftpHlBody 抽出（MVVM 整改 P4）。
 *
 * hlLines 用 @Link 而非 @Prop：V1 的 @Prop 会对值做深拷贝，而这个数组
 * 是「全文逐 token」的二维结构，深拷贝开销与文件大小成正比。
 */

import { HlToken, SyntaxHighlighter } from '../model/SyntaxHighlighter';
import { COL_FG } from '../model/remote/TerminalColors';
import { FONT_S, SP_M, SP_S } from '../model/Theme';

@Component
export struct SftpHlBody {
  @Link hlLines: HlToken[][];
  /** 编辑器当前全文（token 超限退化为纯文本时使用） */
  @Prop textContent: string;
  /** true = 撑满可用高度 */
  @Prop fill: boolean;

  /** 行 key：行号 + 整行文本（文本变化时强制重建，避免高亮错位） */
  private hlLineKey(line: HlToken[], li: number): string {
    let text: string = '';
    for (let k = 0; k < line.length; k++) {
      text += line[k].text;
    }
    return li.toString() + '|' + text;
  }

  /** token key：序号 + 颜色 + 文本 */
  private hlTokenKey(tok: HlToken, ti: number): string {
    return ti.toString() + '|' + tok.color + '|' + tok.text;
  }

  build() {
    Column() {
      if (this.hlLines.length === 0 && this.textContent.length > 0) {
        // token 超限退化：纯文本
        Text(SyntaxHighlighter.preserveSpaces(this.textContent))
          .width('100%')
          .textAlign(TextAlign.Start)
          .fontSize(FONT_S)
          .fontColor(COL_FG)
          .fontFamily('monospace')
          .lineHeight(20)
      } else {
        ForEach(this.hlLines, (line: HlToken[], li: number) => {
          Text() {
            ForEach(line, (tok: HlToken, ti: number) => {
              Span(tok.text)
                .fontColor(tok.color)
            }, (tok: HlToken, ti: number): string => this.hlTokenKey(tok, ti))
          }
          .width('100%')
          .textAlign(TextAlign.Start)
          .fontSize(FONT_S)
          .fontFamily('monospace')
          .lineHeight(20)
          .constraintSize({ minHeight: 20 })
        }, (line: HlToken[], li: number): string => this.hlLineKey(line, li))
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
    // 内边距与上层 TextArea 完全一致，保证高亮文字与输入光标同行同位
    .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_S })
    .constraintSize({ minHeight: this.fill ? '100%' : 0 })
  }
}
