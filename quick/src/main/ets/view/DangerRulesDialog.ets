/**
 * 危险规则弹窗（插件中心 →「危险规则」→「打开」）。
 *
 * 干什么：把危险命令防火墙的规则表摆出来，**每条一个开关 + 一个档位切换**（高危 ⇄ 提示，
 * 内置规则同样可切），并允许添加 / 删除自定义规则。
 * 与「文本高亮规则」是同一套形态（整表持久化 + 每条一个开关 + 自定义追加），只是判定时机
 * 不同：高亮规则作用于屏幕上的文本，这里作用于**回车执行前**的命令行。
 *
 * 数据归属：规则表由页面持有并落盘（Index.dangerRules / Index.saveDangerRules），
 * 本组件只做「展示 + 改完回调 onSave」，与 KeyBarDialog 同一约定 —— 组件不碰偏好库。
 *
 * 为什么规则名要限制长度、且不许重名：block 档的「确认词」就是规则名本身
 * （见 DangerGuard.confirmWord），用户得逐字打出来才放行；太长打不动，重名则分不清拦的是哪条。
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FONT_XS, RAD_S, SP_XS, SP_S, SP_M, SP_L, BTN_TYPE, withAlpha } from '../model/Theme';
import { DOMAIN } from '../common/AppConstants';
import { DangerRule } from '../model/Types';
import { DialogShell } from './DialogShell';

// 颜色别名一律以别名导入 token（export let + 实时绑定），随外观主题切换
import { T_TEXT_PRIMARY as COL_FG, T_TEXT_MUTED as COL_FG_DIM,
  T_ACCENT as COL_ACCENT, T_BG_PANEL_ALT as COL_CARD, T_BG_ELEVATED as COL_PANEL,
  T_DANGER as COL_RED, T_WARNING as COL_WARN, T_BORDER_SUBTLE as COL_BORDER } from '../model/Theme';

@Component
export struct DangerRulesDialog {
  // 规则全表（含用户开关状态与自定义规则）。@Link：改动直接写回页面侧的真值，
  // 判定用的是同一份数据，所以改完立刻生效（下一次回车就按新表判）
  @Link rules: DangerRule[];
  @Link dialogOpacity: number;
  /** 规则被改过：由页面负责落盘 */
  onSave: () => void = (): void => {};
  onClose: () => void = (): void => {};

  // 添加表单的草稿（本地状态，不持久化；关掉弹窗即丢弃）
  @State showAdd: boolean = false;
  @State newName: string = '';
  @State newPattern: string = '';
  @State newWhy: string = '';
  @State newLevel: string = 'warn';
  @State newIgnoreCase: boolean = false;
  @State err: string = '';

  private builtinRules(): DangerRule[] {
    return this.rules.filter((r: DangerRule): boolean => r.builtin);
  }

  private customRules(): DangerRule[] {
    return this.rules.filter((r: DangerRule): boolean => !r.builtin);
  }

  private enabledCount(): number {
    let n = 0;
    for (const r of this.rules) {
      if (r.enabled) {
        n++;
      }
    }
    return n;
  }

  /** 是否所有规则都开着（一键全开/全关按钮的文案与动作都由它决定，与高亮规则同一条约定） */
  private allOn(): boolean {
    return this.rules.length > 0 && this.rules.every((r: DangerRule): boolean => r.enabled);
  }

  private toggleAll(): void {
    const on = !this.allOn();
    this.rules = this.rules.map((r: DangerRule): DangerRule => {
      return { id: r.id, name: r.name, pattern: r.pattern, ignoreCase: r.ignoreCase,
        level: r.level, levelCustom: r.levelCustom, why: r.why, enabled: on, builtin: r.builtin };
    });
    this.onSave();
  }

  private setEnabled(rule: DangerRule, on: boolean): void {
    this.rules = this.rules.map((r: DangerRule): DangerRule => {
      if (r.id !== rule.id) {
        return r;
      }
      return { id: r.id, name: r.name, pattern: r.pattern, ignoreCase: r.ignoreCase,
        level: r.level, levelCustom: r.levelCustom, why: r.why, enabled: on, builtin: r.builtin };
    });
    this.onSave();
  }

  /**
   * 切换一条规则的档位：高危（执行前要逐字打出规则名）⇄ 提示（一次确认即可）。
   *
   * 内置规则也允许改档：「哪些命令算高危」取决于使用场景（有人从不碰数据库，却天天在容器里
   * `prune`），客户端没必要替用户定死。改过的档位打上 `levelCustom` 标记 —— 将来升级内置
   * 规则表时，预设的新等级不会把用户调过的这一条覆盖回去（见 Types.migrateDangerRules）。
   */
  private setLevel(rule: DangerRule, level: string): void {
    if (rule.level === level) {
      return;
    }
    this.rules = this.rules.map((r: DangerRule): DangerRule => {
      if (r.id !== rule.id) {
        return r;
      }
      return { id: r.id, name: r.name, pattern: r.pattern, ignoreCase: r.ignoreCase,
        level: level, levelCustom: true, why: r.why, enabled: r.enabled, builtin: r.builtin };
    });
    // 诊断日志：出现「点了没反应」时先看这行 —— 没有它 = 点击没到（命中/热区问题）；
    // 有它而界面没变 = 渲染没跟上（ForEach key 那类问题）。两种修法完全不同。
    hilog.info(DOMAIN, 'guard', 'rule level: %{public}s -> %{public}s',
      rule.name, level === 'block' ? 'block' : 'warn');
    this.onSave();
  }

  /** 删掉一条自定义规则（内置规则不给删：它们是规则的「官方定义」，只能关掉） */
  private removeCustom(rule: DangerRule): void {
    this.rules = this.rules.filter((r: DangerRule): boolean => r.id !== rule.id);
    this.onSave();
  }

  private resetForm(): void {
    this.newName = '';
    this.newPattern = '';
    this.newWhy = '';
    this.newLevel = 'warn';
    this.newIgnoreCase = false;
    this.err = '';
  }

  /**
   * 添加自定义规则。三道校验都是「不校验会真的出事」的那种：
   * 名字为空 → 高危档没有确认词可打；重名 → 分不清拦的是哪条；正则非法 → 判定时静默跳过，
   * 用户会以为规则生效了却什么都没拦到。
   */
  private addRule(): void {
    const name = this.newName.trim();
    const pattern = this.newPattern.trim();
    if (name.length === 0) {
      this.err = '请填写规则名';
      return;
    }
    if (name.length > 24) {
      this.err = '规则名不超过 24 个字符（高危档要逐字打出它才能放行）';
      return;
    }
    if (this.rules.some((r: DangerRule): boolean => r.name === name)) {
      this.err = '已有同名规则；规则名同时是确认词，不能重复';
      return;
    }
    if (pattern.length === 0) {
      this.err = '请填写正则表达式';
      return;
    }
    try {
      new RegExp(pattern);
    } catch (e) {
      this.err = '正则不合法：检查括号、转义与量词是否正确';
      return;
    }
    const why = this.newWhy.trim().length > 0
      ? this.newWhy.trim()
      : '自定义规则：命中后需要确认才会执行';
    const rule: DangerRule = {
      // 自定义规则追加在表尾 —— 判定顺序在全部内置规则之后（见 Types.migrateDangerRules）
      id: 'c' + Date.now().toString(),
      name: name,
      pattern: pattern,
      ignoreCase: this.newIgnoreCase,
      level: this.newLevel,
      why: why,
      enabled: true,
      builtin: false,
    };
    this.rules = this.rules.concat([rule]);
    this.onSave();
    this.showAdd = false;
    this.resetForm();
    this.getUIContext().getPromptAction().showToast({ message: '已添加规则：' + name });
  }

  // ForEach 的 key：把开关状态**和档位**都编进去。key 不变时 ArkUI 会复用原有子组件、
  // 不重新渲染这一行 —— 档位切换踩过这个坑：数据改了、屏幕上是旧的高亮，用户以为「点不动」。
  private ruleKey(r: DangerRule): string {
    return r.id + (r.enabled ? ':1' : ':0') + (r.level === 'block' ? ':B' : ':W');
  }

  /**
   * 档位切换：两颗小胶囊「高危 / 提示」，当前档高亮，点另一颗即切换（内置规则同样可切）。
   *
   * 为什么用两颗并排、而不是一颗可点的标签：一颗标签看不出「能点、且还有另一档」，
   * 而这里要表达的正是「这条的强度是可选的」—— 当前档位与可选档位一眼可见。
   */
  @Builder
  levelSwitch(r: DangerRule) {
    Row() {
      this.levelChip('block', r)
      this.levelChip('warn', r)
    }
    .alignItems(VerticalAlign.Center)
    .borderRadius(RAD_S)
    .backgroundColor(withAlpha(COL_FG_DIM, 10))
  }

  /**
   * 单颗档位胶囊：选中态用该档自己的颜色（高危红 / 提示黄）+ 一圈同色描边，未选态是暗字。
   *
   * 热区与点击回弹是刻意给的：这一排的动作控件里 Toggle 是系统控件、天生「能点」，
   * 而文字胶囊需要自己表达这一点 —— 内边距撑到 ~26vp 高，点下去有缩放回弹。
   */
  @Builder
  levelChip(level: string, r: DangerRule) {
    Text(level === 'block' ? '高危' : '提示')
      .fontSize(FONT_XS)
      .fontColor(r.level === level ? (level === 'block' ? COL_RED : COL_WARN) : COL_FG_DIM)
      .padding({ left: 7, right: 7, top: 4, bottom: 4 })
      .borderRadius(RAD_S)
      .backgroundColor(r.level === level
        ? withAlpha(level === 'block' ? COL_RED : COL_WARN, 20)
        : withAlpha(COL_FG_DIM, 0))
      .border({
        width: 1,
        color: r.level === level
          ? withAlpha(level === 'block' ? COL_RED : COL_WARN, 60)
          : withAlpha(COL_FG_DIM, 0)
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
      .onClick((): void => {
        this.setLevel(r, level);
      })
  }

  @Builder
  ruleRow(r: DangerRule) {
    Row({ space: SP_S }) {
      Column({ space: 2 }) {
        Row({ space: SP_XS }) {
          Text(r.name)
            .fontSize(FONT_XS)
            .fontColor(COL_FG)
          if (!r.builtin) {
            Text('自定义')
              .fontSize(FONT_XS)
              .fontColor(COL_ACCENT)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(RAD_S)
              .backgroundColor(withAlpha(COL_ACCENT, 20))
          }
        }
        .alignItems(VerticalAlign.Center)

        Text(r.why)
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        // 正则原样显示：用户自查「到底拦什么」，比一句自然语言说明更可信
        Text(r.pattern)
          .fontSize(FONT_XS)
          .fontColor(withAlpha(COL_FG_DIM, 70))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (!r.builtin) {
        Text('删除')
          .fontSize(FONT_XS)
          .fontColor(COL_RED)
          .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
          .onClick((): void => {
            this.removeCustom(r);
          })
      }
      // 档位胶囊放在开关**前面**（同一排动作区）：一来「点它切换」的目标更明确，
      // 二来它和开关一样是「这一行的操作」，挨着放比塞在规则名后面更像能点的东西
      this.levelSwitch(r)
      Toggle({ type: ToggleType.Switch, isOn: r.enabled })
        .selectedColor(COL_ACCENT)
        .onChange((on: boolean): void => {
          this.setEnabled(r, on);
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: SP_M, right: SP_S, top: SP_S, bottom: SP_S })
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  @Builder
  levelOption(level: string, label: string, desc: string) {
    Column({ space: 2 }) {
      Text(label)
        .fontSize(FONT_XS)
        .fontColor(this.newLevel === level ? COL_ACCENT : COL_FG)
      Text(desc)
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_S, right: SP_S, top: SP_XS, bottom: SP_XS })
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({
      width: 1,
      color: this.newLevel === level ? COL_ACCENT : withAlpha(COL_ACCENT, 0)
    })
    .onClick((): void => {
      this.newLevel = level;
    })
  }

  @Builder
  addForm() {
    Column({ space: SP_S }) {
      Text('添加自定义规则')
        .fontSize(FONT_XS)
        .fontColor(COL_FG)
        .width('100%')
      TextInput({ text: this.newName, placeholder: '规则名（高危档要逐字打出它才能放行）' })
        .fontSize(FONT_XS)
        .height(34)
        .onChange((v: string): void => {
          this.newName = v;
        })
      TextInput({ text: this.newPattern, placeholder: '正则表达式，例如 rm\\s+-rf\\s+/' })
        .fontSize(FONT_XS)
        .height(34)
        .onChange((v: string): void => {
          this.newPattern = v;
        })
      Row({ space: SP_S }) {
        this.levelOption('block', '高危', '执行前要逐字打出规则名')
        this.levelOption('warn', '提示', '执行前一次确认即可')
      }
      .width('100%')

      Row({ space: SP_S }) {
        TextInput({ text: this.newWhy, placeholder: '为什么危险（可留空）' })
          .fontSize(FONT_XS)
          .height(34)
          .layoutWeight(1)
          .onChange((v: string): void => {
            this.newWhy = v;
          })
        Text('忽略大小写')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
        Toggle({ type: ToggleType.Switch, isOn: this.newIgnoreCase })
          .selectedColor(COL_ACCENT)
          .onChange((on: boolean): void => {
            this.newIgnoreCase = on;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.err.length > 0) {
        Text(this.err)
          .fontSize(FONT_XS)
          .fontColor(COL_RED)
          .width('100%')
      }

      Row({ space: SP_S }) {
        Button('添加')
          .type(BTN_TYPE)
          .height(28)
          .fontSize(FONT_XS)
          .backgroundColor(COL_ACCENT)
          .onClick((): void => {
            this.addRule();
          })
        Button('取消')
          .type(BTN_TYPE)
          .height(28)
          .fontSize(FONT_XS)
          .backgroundColor(COL_CARD)
          .fontColor(COL_FG)
          .border({ width: 1, color: COL_BORDER })
          .onClick((): void => {
            this.showAdd = false;
            this.resetForm();
          })
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(SP_M)
    .borderRadius(RAD_S)
    .backgroundColor(COL_CARD)
    .border({ width: 1, color: COL_BORDER })
  }

  @Builder
  body() {
    Column({ space: SP_S }) {
      Text('回车执行前判定，列表顺序就是判定顺序（先命中先报）。点每行右侧开关前面的'
        + '「高危 / 提示」胶囊即可切换确认强度：高危要逐字打出规则名才放行，提示确认一次即可。'
        + '改动即时生效。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')

      Row({ space: SP_S }) {
        Text('已启用 ' + this.enabledCount().toString() + ' / ' + this.rules.length.toString() + ' 条')
          .fontSize(FONT_XS)
          .fontColor(COL_FG_DIM)
          .layoutWeight(1)
        Text(this.allOn() ? '一键全关' : '一键全开')
          .fontSize(FONT_XS)
          .fontColor(COL_ACCENT)
          .onClick((): void => {
            this.toggleAll();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: SP_S }) {
          ForEach(this.builtinRules(), (r: DangerRule): void => {
            this.ruleRow(r)
          }, (r: DangerRule): string => this.ruleKey(r))

          Divider().color(COL_BORDER)

          Row({ space: SP_S }) {
            Text('自定义规则')
              .fontSize(FONT_XS)
              .fontColor(COL_FG)
              .layoutWeight(1)
            Text(this.showAdd ? '收起' : '+ 添加规则')
              .fontSize(FONT_XS)
              .fontColor(COL_ACCENT)
              .onClick((): void => {
                this.showAdd = !this.showAdd;
                this.err = '';
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.showAdd) {
            this.addForm()
          }

          if (this.customRules().length === 0 && !this.showAdd) {
            Text('还没有自定义规则。上面内置规则都是「先看命令、再看目标」的写法；'
              + '自己想加的（例如内部系统的危险脚本名）可以加在这里。')
              .fontSize(FONT_XS)
              .fontColor(COL_FG_DIM)
              .width('100%')
          }

          ForEach(this.customRules(), (r: DangerRule): void => {
            this.ruleRow(r)
          }, (r: DangerRule): string => this.ruleKey(r))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Auto)

      Text('关掉某条规则就不再拦它；总开关（危险命令防护）在终端右键菜单里，'
        + '插件中心这一项的启用开关拨的也是它。')
        .fontSize(FONT_XS)
        .fontColor(COL_FG_DIM)
        .width('100%')
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SP_L, right: SP_L, top: SP_M, bottom: SP_M })
  }

  build() {
    DialogShell({
      title: '危险规则',
      // 与插件中心同款「比例宽 + 数值封顶」：固定宽在窄窗口会溢出
      widthRatio: '88%',
      maxWidthCap: 760,
      maxHeightRatio: '80%',
      // 必须给固定高度：内容区的 Scroll 吃 layoutWeight(1)，父级高度不定时它会塌成 0
      panelFixedHeight: '72%',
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
}
