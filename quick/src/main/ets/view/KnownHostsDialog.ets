/**
 * 主机密钥管理（known_hosts）。
 *
 * 为什么需要它：TOFU（首次连接信任）攒下来的主机密钥**只能加、不能减** —— 换机器、重装系统、
 * 重建容器、路由器刷固件之后，同一地址的主机密钥就变了，连接会卡在「密钥已变更」的确认框上，
 * 而用户没有任何地方能看到、删除那条旧记录。这里把全文摊开给用户，支持逐条删除与清空。
 *
 * 数据通道：原生只暴露「导出全文 / 用文本整体覆盖」两个动作（见 ffi.rs 的
 * quick_known_hosts_export / quick_known_hosts_replace）。删除一条 = 改文本 + 写回，
 * 这样存储层的分组 / 去重 / 排序规则仍然只由 Rust 那一侧负责。
 */
import testNapi from 'libquick.so';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DOMAIN } from '../common/AppConstants';
import { T_TEXT_PRIMARY, T_TEXT_MUTED, T_BORDER_SUBTLE, T_ACCENT, T_DANGER, T_BTN_SECONDARY,
  FONT_XS, FONT_S, BTN_TYPE, SP_M, SP_S, SP_XS } from '../model/Theme';
import { T_BG_ELEVATED } from '../model/Theme';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_BORDER_SUBTLE as COL_BORDER, T_ACCENT as COL_ACCENT, T_DANGER as COL_RED,
  T_BG_ELEVATED as COL_PANEL } from '../model/Theme';

/** 一条 known_hosts 记录的展示形态：`主机 密钥类型 base64…` */
interface KnownHostRow {
  /** 原始整行（写回时按它拼回去，不做任何重排） */
  raw: string;
  host: string;
  keyType: string;
  /** base64 的前若干字符（完整串太长，列表里没有信息量） */
  short: string;
}

function splitRow(raw: string): KnownHostRow {
  const parts = raw.split(' ');
  if (parts.length < 3) {
    // 形态不标准（例如将来格式变化）：原样展示，保证仍能看到与删除
    return { raw: raw, host: raw, keyType: '', short: '' };
  }
  const b64 = parts[2];
  return {
    raw: raw,
    host: parts[0],
    keyType: parts[1],
    short: b64.length > 20 ? b64.substring(0, 20) + '…' : b64,
  };
}

@Component
export struct KnownHostsDialog {
  @Link dialogOpacity: number;
  onClose: () => void = (): void => {};

  @State rows: KnownHostRow[] = [];
  @State status: string = '';
  @State confirmingClear: boolean = false;

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    try {
      const text = testNapi.quickKnownHostsExport();
      const list: KnownHostRow[] = [];
      for (const raw of text.split('\n')) {
        const line = raw.trim();
        if (line.length > 0) {
          list.push(splitRow(line));
        }
      }
      this.rows = list;
      this.status = list.length === 0 ? '暂无已信任的主机密钥' : ('共 ' + list.length + ' 条');
      this.confirmingClear = false;
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'known_hosts export err: %{public}s', JSON.stringify(e));
      this.rows = [];
      this.status = '读取失败';
    }
  }

  /**
   * 写回。**空行必须滤掉**：存储层是 `content.lines()` 逐行保存的，空行会变成一条垃圾记录。
   * 末尾补一个换行只是为了和导出格式一致（导出就是每行一个 \n）。
   */
  private writeBack(next: KnownHostRow[]): void {
    const lines: string[] = [];
    for (const r of next) {
      if (r.raw.length > 0) {
        lines.push(r.raw);
      }
    }
    const text = lines.length === 0 ? '' : lines.join('\n') + '\n';
    try {
      const rc = testNapi.quickKnownHostsReplace(text);
      if (rc !== 0) {
        this.status = '写入失败(' + rc + ')';
        return;
      }
      this.reload();
    } catch (e) {
      hilog.error(DOMAIN, 'quickcore', 'known_hosts replace err: %{public}s', JSON.stringify(e));
      this.status = '写入失败';
    }
  }

  private removeAt(index: number): void {
    const next = this.rows.slice();
    next.splice(index, 1);
    this.writeBack(next);
  }

  build() {
    DialogShell({
      title: '主机密钥',
      panelWidth: 520,
      widthRatio: '92%',
      maxHeightRatio: '80%',
      panelFixedHeight: 480,
      panelBase: COL_PANEL,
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
    Column() {
      Text('服务器主机密钥（known_hosts）。删掉某条后，下次连接该主机会像首次连接一样重新询问并信任。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
        .padding({ left: SP_M, right: SP_M, top: SP_M, bottom: SP_S })

      Row({ space: SP_S }) {
        Text(this.status)
          .fontSize(FONT_XS)
          .fontColor(COL_FG)
          .layoutWeight(1)
        Button('刷新')
          .type(BTN_TYPE)
          .height(26)
          .fontSize(FONT_XS)
          .backgroundColor(T_BTN_SECONDARY)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick((): void => {
            this.reload();
          })
        if (this.confirmingClear) {
          Button('确认清空')
            .type(BTN_TYPE)
            .height(26)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_RED)
            .border({ width: 1, color: COL_RED })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              this.writeBack([]);
            })
          Button('取消')
            .type(BTN_TYPE)
            .height(26)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_FG)
            .border({ width: 1, color: COL_BORDER })
            .onClick((): void => {
              this.confirmingClear = false;
            })
        } else {
          Button('全部清空')
            .type(BTN_TYPE)
            .height(26)
            .fontSize(FONT_XS)
            .backgroundColor(T_BTN_SECONDARY)
            .fontColor(COL_RED)
            .border({ width: 1, color: COL_BORDER })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick((): void => {
              // 两步确认：清空是不可逆的（虽然下次连接会重新信任，但会丢掉全部已信任记录）
              this.confirmingClear = true;
            })
        }
      }
      .width('100%')
      .padding({ left: SP_M, right: SP_M, bottom: SP_S })
      .alignItems(VerticalAlign.Center)

      if (this.rows.length === 0) {
        Text(this.status)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding(30)
      } else {
        List() {
          ForEach(this.rows, (r: KnownHostRow, index: number): void => {
            ListItem() {
              Row() {
                Column() {
                  Text(r.host)
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Text(r.keyType + (r.short.length > 0 ? '  ' + r.short : ''))
                    .fontSize(FONT_XS)
                    .fontColor(COL_FG_DIM)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                    .margin({ top: 2 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                Text('删除')
                  .fontSize(FONT_XS)
                  .fontColor(COL_RED)
                  .padding({ left: SP_S, right: SP_S, top: 2, bottom: 2 })
                  .borderRadius(4)
                  .border({ width: 1, color: COL_BORDER })
                  .margin({ left: SP_S })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                  .onClick((): void => {
                    this.removeAt(index);
                  })
              }
              .width('100%')
              .padding({ top: SP_S, bottom: SP_S, left: SP_M, right: SP_M })
              .border({ width: { bottom: 1 }, color: COL_BORDER })
              .alignItems(VerticalAlign.Center)
            }
          }, (r: KnownHostRow): string => r.raw)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      }

      Row() {
        Text('密钥变更时提示「已变更」的原因就在这里：删掉旧记录即可按新密钥重新信任。')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: SP_M, right: SP_M, top: SP_S, bottom: SP_M })
    }
    .width('100%')
    .height('100%')
  }
}
