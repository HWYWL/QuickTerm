/**
 * 客户端连接详情（Redis 会话 → 右栏「客户端」→ 点某一行）。
 *
 * 只读：只呈现 `CLIENT LIST` 给出的东西，不带任何操作。
 * （`CLIENT KILL` 会真的踢掉业务连接，要不要给这个入口是另一个决定，没顺手塞进来。）
 *
 * 数据是**打开时的快照**：列表每 5 秒换一批新对象，详情页不做实时联动 ——
 * 要看变化关掉再点一次即可（列表里那行 omem 色块本身是实时的）。
 *
 * 字段按版本差异处理：已知的给中文标签并按固定顺序排，其余的进「其他字段」原样列出。
 * 这样 7.0 的 tot-net-* / resp、7.2 的 lib-name、以及被托管实例裁剩的字段都不会漏。
 */
import { DIALOG_W_S, DIALOG_MAX_H, FONT_XS, FONT_S, SP_S, SP_M, SP_L,
  T_TEXT_MUTED, T_TEXT_PRIMARY, T_TEXT_SECONDARY, T_BORDER_SUBTLE,
  T_DANGER, T_WARNING } from '../model/Theme';
import { RedisClientRow, formatRedisUptime } from '../model/remote/RedisProtocolParser';
import { fmtBytes } from './MonitorPanel';
import { DialogShell } from './DialogShell';

interface LabelRow {
  key: string;
  label: string;
}

// 已知字段的展示顺序与中文标签（只列**存在**的那些，见 presentLabels）
const LABELS: LabelRow[] = [
  { key: 'id', label: 'ID' },
  { key: 'addr', label: '地址' },
  { key: 'laddr', label: '本地地址' },
  { key: 'name', label: '连接名' },
  { key: 'user', label: '用户' },
  { key: 'age', label: '连接时长' },
  { key: 'idle', label: '空闲' },
  { key: 'db', label: '库' },
  { key: 'cmd', label: '最后命令' },
  { key: 'omem', label: '输出缓冲' },
  { key: 'obl', label: '输出缓冲条数' },
  { key: 'oll', label: '输出链表长度' },
  { key: 'qbuf', label: '查询缓冲' },
  { key: 'qbuf-free', label: '查询缓冲剩余' },
  { key: 'rbs', label: '接收缓冲' },
  { key: 'rbp', label: '发送缓冲' },
  { key: 'tot-mem', label: '该连接内存' },
  { key: 'multi', label: '事务内命令' },
  { key: 'watch', label: '监视键数' },
  { key: 'sub', label: '频道订阅' },
  { key: 'psub', label: '模式订阅' },
  { key: 'ssub', label: '分片订阅' },
  { key: 'resp', label: 'RESP 版本' },
  { key: 'lib-name', label: '客户端库' },
  { key: 'lib-ver', label: '库版本' },
  { key: 'events', label: '事件' },
  { key: 'flags', label: '标志' }
];

// 这几个字段的值是字节数，展示时换算（原文仍可在「其他字段」里对照）
const BYTE_KEYS: string[] = ['omem', 'qbuf', 'qbuf-free', 'rbs', 'rbp', 'tot-mem'];

@Component
export struct RedisClientDialog {
  // 要展示的那一行。由页面按 id 从当前列表里取（所以是实时的），
  // 取不到时退回上一次的副本 —— 见 Index.redisClientRow
  c: RedisClientRow = new RedisClientRow();
  // 弹窗面板不透明度（%），由 Index 传入，与其它弹窗一致
  @Prop dialogOpacity: number = 30;
  onClose: () => void = (): void => {};

  build() {
    DialogShell({
      title: '客户端详情',
      panelWidth: DIALOG_W_S,
      panelDraggable: true,
      dialogOpacity: this.dialogOpacity,
      onClose: (): void => {
        this.onClose();
      },
      content: (): void => {
        this.body()
      }
    })
  }

  // 注意：这个方法**不能叫 valueOf** —— 它和 Object.prototype.valueOf 撞名，
  // 而 ArkUI 要求 struct 可赋值给 Object，于是编译期报
  // 「Property 'valueOf' is private in type ... but not in type 'Object'」，
  // 且报错指向结构的行号，很难一眼看出是命名问题。
  private fieldText(key: string): string {
    const v = this.c.fields.get(key);
    if (v === undefined || v.length === 0) {
      return '—';
    }
    if (key === 'age' || key === 'idle') {
      const n = parseInt(v);
      return isNaN(n) ? v : (n + ' 秒 · ' + formatRedisUptime(n));
    }
    if (BYTE_KEYS.includes(key)) {
      const n = parseInt(v);
      return isNaN(n) ? v : (fmtBytes(n) + '（' + v + ' 字节）');
    }
    if (key === 'multi' && v === '-1') {
      return '不在事务中';
    }
    return v;
  }

  // 值文字色：只有输出缓冲值得变色 —— 它涨起来就是「这条连接不读数据」的信号
  private valueColor(key: string): string {
    if (key !== 'omem') {
      return T_TEXT_PRIMARY;
    }
    if (this.c.omem >= 1024 * 1024) {
      return T_DANGER;
    }
    if (this.c.omem >= 128 * 1024) {
      return T_WARNING;
    }
    return T_TEXT_PRIMARY;
  }

  private present(): LabelRow[] {
    const out: LabelRow[] = [];
    for (const l of LABELS) {
      if (this.c.fields.has(l.key)) {
        out.push(l);
      }
    }
    return out;
  }

  private others(): string[] {
    const out: string[] = [];
    this.c.fields.forEach((_v: string, k: string): void => {
      let known = false;
      for (const l of LABELS) {
        if (l.key === k) {
          known = true;
          break;
        }
      }
      if (!known) {
        out.push(k);
      }
    });
    return out;
  }

  @Builder
  kv(label: string, value: string, color: string) {
    Row() {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_MUTED)
        .width(92)
        .maxLines(1)
      Text(value)
        .fontSize(FONT_XS)
        .fontColor(color)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      // 抬头：地址优先（人认地址，不认 id）
      Text(this.c.addr.length > 0 ? this.c.addr : ('连接 id ' + this.c.id))
        .fontSize(FONT_S)
        .fontColor(T_TEXT_PRIMARY)
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.c.name.length > 0 ? ('名称：' + this.c.name) : '（未设置连接名）')
        .fontSize(FONT_XS)
        .fontColor(T_TEXT_SECONDARY)
        .width('100%')
        .maxLines(1)

      Divider().color(T_BORDER_SUBTLE).margin({ top: SP_S, bottom: SP_S })

      Scroll() {
        Column({ space: SP_S }) {
          ForEach(this.present(), (l: LabelRow) => {
            this.kv(l.label, this.fieldText(l.key), this.valueColor(l.key))
          }, (l: LabelRow): string => 'k' + l.key)

          if (this.others().length > 0) {
            Divider().color(T_BORDER_SUBTLE).margin({ top: SP_S, bottom: SP_S })
            Text('其他字段')
              .fontSize(FONT_XS)
              .fontColor(T_TEXT_SECONDARY)
              .width('100%')
            ForEach(this.others(), (k: string) => {
              this.kv(k, this.fieldText(k), T_TEXT_PRIMARY)
            }, (k: string): string => 'o' + k)
          }

          Text('取数为打开时的快照；列表里 omem 色块是实时的（≥128KB 黄，≥1MB 红）。')
            .fontSize(FONT_XS)
            .fontColor(T_TEXT_MUTED)
            .width('100%')
            .margin({ top: SP_M })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .constraintSize({ maxHeight: DIALOG_MAX_H })
    .padding({ left: SP_L, right: SP_L, bottom: SP_L })
    .alignItems(HorizontalAlign.Start)
  }
}
