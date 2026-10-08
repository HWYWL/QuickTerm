/**
 * 插件中心：功能注册表 + 启用状态。
 *
 * 为什么要这一层：工具栏的一级图标越加越多，而「新增一个功能」与「这个功能是否被使用」
 * 是两件事。这里把功能收敛成数据（PLUGIN_LIST），工具栏只留一个统一入口（TabBarView 的
 * puzzle 图标），功能的位置、说明与开关全部由本表驱动 —— 新增插件不必再动工具栏。
 *
 * 两类插件：
 *   kind = 'open'  —— 点击打开一个既有弹窗（批量命令执行 / 命令片段 / SSH 密钥）。
 *                     停用后入口一并失效：插件中心里点不开，工具栏上的对应图标也不再显示。
 *   kind = 'panel' —— 启用后在界面上常驻一块面板（例如计划中的「编辑器右侧 mini 地图」）。
 *                     这类插件在插件中心里没有「打开」动作，只有开关，
 *                     由 Index 的 build 按 pluginOn(id) 决定是否渲染面板。
 *
 * 新增一个插件：
 *   1. 在 PLUGIN_LIST 里加一条（列在哪个分类、叫什么、什么图标、默认开关）；
 *   2. open 类：在 Index.openPlugin() 的分支里接上要打开的弹窗；
 *      panel 类：在 Index 的 build 里按 this.pluginOn(id) 渲染面板。
 *   两处都是「加一段」，不需要改插件中心本身。
 *
 * 状态持久化在 uiprefs 库的 'plugins' 键，且**只存与默认值不同的项**（形如
 * ["snippets:0"]）—— 这样将来给某个插件改 defaultOn，不会被用户老配置里的死值盖住。
 */

export const PLUGIN_KIND_OPEN: string = 'open';
export const PLUGIN_KIND_PANEL: string = 'panel';

// 插件 id（Index.openPlugin 按它分派，不要在别处再写字面量）
export const PLUGIN_DASHBOARD: string = 'dashboard';
export const PLUGIN_DOCKER: string = 'docker';
export const PLUGIN_MINIMAP: string = 'minimap';
export const PLUGIN_KEYBAR: string = 'keybar';
export const PLUGIN_BATCH_EXEC: string = 'batch-exec';
export const PLUGIN_SNIPPETS: string = 'snippets';
export const PLUGIN_SSH_KEYS: string = 'ssh-keys';
export const PLUGIN_HOST_KEYS: string = 'host-keys';
export const PLUGIN_DANGER_RULES: string = 'danger-rules';
export const PLUGIN_OPS_REPORT: string = 'ops-report';
export const PLUGIN_MACHINE_RECORD: string = 'machine-record';
export const PLUGIN_PERF_PANEL: string = 'perf-panel';
export const PLUGIN_STORAGE_CLEAN: string = 'storage-clean';
export const PLUGIN_PORT_USAGE: string = 'port-usage';

// 持久化键（uiprefs 库内）
export const PLUGIN_PREF_KEY: string = 'plugins';

// 覆盖项里的标签：存成 '<id>:<标签>'。启用那族**保持字面量 '1'/'0' 不变** ——
// 老版本落盘的配置就是这个格式，改字面量会让老用户的开关状态全部读不出来。
const ENABLE_ON_TAG: string = '1';
const ENABLE_OFF_TAG: string = '0';
// 「固定到左侧图标栏」与启用状态共用同一个数组、同一次 flush，用 p 前缀区分两族
const PIN_ON_TAG: string = 'p1';
const PIN_OFF_TAG: string = 'p0';

// 分类 id（UI 用 PLUGIN_CAT_ALL 表示「全部」，它不是真实分类）
export const PLUGIN_CAT_ALL: string = 'all';
export const PLUGIN_CAT_OVERVIEW: string = 'overview';
export const PLUGIN_CAT_OPS: string = 'ops';
export const PLUGIN_CAT_SECURITY: string = 'security';
export const PLUGIN_CAT_UI: string = 'ui';

export interface PluginCategory {
  id: string;
  name: string;
}

/**
 * 分类表。顺序即插件中心里分类条的显示顺序（「全部」由 UI 自己加在最前）。
 *
 * 表里允许留暂时没有插件的分类（例如「界面增强」）：分类条只列出**有插件**的分类，
 * 所以留空不会在界面上露出一个点进去空无一物的入口，等 mini 地图这类插件落地后
 * 该分类会自动出现。
 */
export const PLUGIN_CATEGORIES: PluginCategory[] = [
  { id: PLUGIN_CAT_OVERVIEW, name: '资源概览' },
  { id: PLUGIN_CAT_OPS, name: '运维效率' },
  { id: PLUGIN_CAT_SECURITY, name: '安全凭据' },
  { id: PLUGIN_CAT_UI, name: '界面增强' },
];

export interface PluginDef {
  id: string;
  name: string;
  desc: string;
  icon: Resource;
  // true = 资源是 app.media 下的自绘单色 SVG，渲染必须走 Image + fillColor；
  // 不填 = 系统符号（sys.symbol.*），走 SymbolGlyph。
  // 这个标记是必需的，两种资源不能混用同一个组件：把 media 资源塞进 SymbolGlyph 是
  // **运行期静默不显示**（不报错、不提示），插件中心里「资产大盘 / 容器管理」两个格子
  // 因此一直是空白。字段含义与 ActivityBar 的 ActivityItem.svg 一致。
  svg?: boolean;
  kind: string;
  // 所属分类（PLUGIN_CATEGORIES 里的 id）
  category: string;
  defaultOn: boolean;
  // 出厂是否就固定到标题栏那一排。只对 kind = open 的插件有意义（panel 类无处可固定）。
  // 与 defaultOn 同一套路：它只是「默认值」，用户取消固定会落一条覆盖项，
  // 因此将来改这里的值仍能对没动过的用户生效
  defaultPinned?: boolean;
}

/**
 * 内置插件清单。图标一律取系统符号库中真实存在的名字（以 SDK 的
 * previewer/common/resources/entry/resources.txt 为准，那里列出了全部
 * `sys.symbol.*` 的字形名）—— 写错名字是运行期静默不显示，编译期不报错。
 */
export const PLUGIN_LIST: PluginDef[] = [
  {
    id: PLUGIN_DASHBOARD,
    name: '资产大盘',
    desc: '汇总所有会话的在线状态、资源趋势与历史活跃度。',
    // 自绘 SVG（与 TabBarView 用的是同一个资源）：symbol.pc 只是一台显示器，
    // 表达不了「资产」这层业务含义
    icon: $r('app.media.ic_asset'),
    svg: true,
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OVERVIEW,
    defaultOn: true,
    // 默认固定在标题栏：它是「看一眼整体状态」的高频入口，出厂就该在那一排上
    defaultPinned: true,
  },
  {
    id: PLUGIN_DOCKER,
    name: '容器管理',
    desc: '查看容器列表、资源占用与日志，并做启停等操作。',
    icon: $r('app.media.ic_docker'),
    svg: true,
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OVERVIEW,
    defaultOn: true,
    // 与资产大盘同理：默认固定，出厂即可从标题栏直接进容器管理
    defaultPinned: true,
  },
  {
    id: PLUGIN_BATCH_EXEC,
    name: '批量命令执行',
    desc: '多选已保存的服务器，并行执行同一条命令并汇总对比。',
    icon: $r('sys.symbol.square_grid_2x2'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OPS,
    defaultOn: true,
  },
  {
    id: PLUGIN_SNIPPETS,
    name: '命令片段',
    desc: '收藏常用命令，点击即发送到当前终端执行。',
    icon: $r('sys.symbol.keyboard'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OPS,
    defaultOn: true,
  },
  {
    // 服务器病历本：把每台机器 30 天内的历史事件串成时间线。数据来自 model/ops/OpsStore
    // （连接 / 断开 / 告警 / 拦截 / 疑似部署重启），「打开」= 机器列表 → 点机器看时间线。
    id: PLUGIN_MACHINE_RECORD,
    name: '服务器病历本',
    desc: '每台机器 30 天内的历史事件（谁连过、断开、告警、拦截、部署重启）串成时间线，接新机器前先看病历。',
    // 符号名取自 SDK 的 resources.txt（写错是**运行期静默不显示**，编译不报错）
    icon: $r('sys.symbol.stethoscope'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OPS,
    // 默认开启：只读展示，不存在「不小心改到东西」的风险
    defaultOn: true,
  },
  {
    // 每日运维战报：连了几台、敲了多少命令、最常用命令、触发几次危险拦截，可分享。
    id: PLUGIN_OPS_REPORT,
    name: '每日运维战报',
    desc: '今天连了几台机器、敲了多少命令、最常用命令与危险拦截次数，带近 7 日趋势，可分享成图片。',
    icon: $r('sys.symbol.doc_text'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OPS,
    defaultOn: true,
  },
  {
    // 性能面板：把 common/Observability.ets 采集到的主线程阻塞/顿挫/异常/崩溃计数与
    // hidebug 的内存、CPU、GC 摆进一个面板。「卡顿时自证清白」指的是：面板若显示
    // 没有阻塞与异常，就能把「是不是应用的问题」排除掉，往系统或对端找原因。
    id: PLUGIN_PERF_PANEL,
    name: '性能面板',
    desc: '主线程阻塞/顿挫次数、JS 异常与崩溃、内存与 GC、CPU 占用，卡顿时先看这里自证清白或定位。',
    icon: $r('sys.symbol.waveform'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OPS,
    // 默认开启：只读采集（自采样每秒一个定时器，代价可忽略），不存在误操作风险
    defaultOn: true,
  },
  {
    // 存储清理：四类沙箱占用各多少 + 分类清理。录像是最容易失控的一项（轮转不删旧文件），
    // 面板里单独给「按保留天数清理」的入口。
    id: PLUGIN_STORAGE_CLEAN,
    name: '存储清理',
    desc: '数据库/录像/日志/传输缓存的占用一览，可分类清理；录像可按保留天数清理，避免越录越占地方。',
    icon: $r('sys.symbol.eraser_line'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OPS,
    defaultOn: true,
  },
  {
    // 端口占用：把远端监听的端口、监听范围（全网 / 仅本机）与占用进程摆出来，
    // 并可就地终止进程释放端口。采集是只读的一条 ss/netstat，杀进程另有二次确认，
    // 所以默认开启 —— 「这台机器到底开了哪些口子」是排查时的常问项。
    id: PLUGIN_PORT_USAGE,
    name: '端口占用',
    desc: '查看已连接主机上正在占用的端口、监听范围与占用进程，可就地终止进程释放端口。',
    // 符号名取自 SDK 的 resources.txt（写错是运行期静默不显示，编译不报错）
    icon: $r('sys.symbol.connection'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OPS,
    defaultOn: true,
  },
  {
    id: PLUGIN_SSH_KEYS,
    name: 'SSH 密钥',
    desc: '生成 / 导入密钥，查看公钥，一键装到服务器。',
    icon: $r('sys.symbol.key'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_SECURITY,
    defaultOn: true,
  },
  {
    // 复用 sys.symbol.key：符号名写错会在构建/运行时炸，这里刻意沿用已验证存在的图标，
    // 不为一个图标去冒未知资源名的风险
    id: PLUGIN_HOST_KEYS,
    name: '主机密钥',
    desc: '查看 / 删除已信任的服务器主机密钥（换机器、重装系统后连不上时来这儿清理）。',
    icon: $r('sys.symbol.key'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_SECURITY,
    defaultOn: true,
  },
  {
    // 「危险规则」的插件开关 = 危险命令防火墙的总开关（终端右键菜单里那个「危险命令防护」
    // 也拨的是它）；这里的「打开」进规则弹窗，逐条开关规则、增删自定义规则 ——
    // 与按键栏同一种「本体 + 打开动作」形态，所以 kind 记为 open。
    //
    // 默认开启：它只会在回车执行前多问一次，误报的代价远小于数据被清掉（与
    // Index 里 dangerGuard 偏好默认值 true 同一条理由）。
    id: PLUGIN_DANGER_RULES,
    name: '危险规则',
    desc: '清盘、抹设备、删库这类命令在执行前拦下；打开可逐条开关规则、切换确认强度，也能添加自定义规则。',
    // 沿用已验证存在的符号名：sys.symbol.* 写错是**运行期静默不显示**（编译不报错），
    // 不为一个图标去冒未知资源名的风险（同上一条 PLUGIN_HOST_KEYS 的取舍）
    icon: $r('sys.symbol.exclamationmark_circle'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_SECURITY,
    defaultOn: true,
  },
  {
    // 第一个 panel 类插件：没有「打开」动作，只有开关，启用后在界面常驻
    id: PLUGIN_MINIMAP,
    name: '日志迷你地图',
    desc: '在终端右缘加一条缩略图：整个回滚缓冲压成彩色刻度并标出当前视口，点按即可跳转。',
    icon: $r('sys.symbol.rectangle_grid_1x2'),
    kind: PLUGIN_KIND_PANEL,
    category: PLUGIN_CAT_UI,
    // 默认关闭。它是叠加在终端右缘的（与原有滚动条同一位置，约 5 个字符宽），
    // 先让用户自己开了看过效果再决定，避免一升级终端就变样
    defaultOn: false,
  },
  {
    // 按键栏本体是一块面板（启用后终端下方常驻一排键），但它同时有「打开」动作：
    // 点开进键位弹窗，逐个勾选要显示哪些键（KEYBAR_KEYS 全部 63 个候选，塞不进插件方块的尺寸）。
    // 所以 kind 记为 open —— 插件中心因此给出「打开 ›」入口，也允许把它固定到标题栏
    // （固定后工具栏那个图标就是键位弹窗的入口）
    id: PLUGIN_KEYBAR,
    name: '触屏按键栏',
    desc: '终端下方常驻一排按键（Esc、Tab、方向键、Ctrl 组合与常用符号），打开可逐个挑选键位。',
    icon: $r('sys.symbol.keyboard'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_UI,
    // 默认关闭：它是常驻界面元素，不该在用户没要求时改变终端布局
    defaultOn: false,
  },
];

function pluginById(id: string): PluginDef | null {
  for (const p of PLUGIN_LIST) {
    if (p.id === id) {
      return p;
    }
  }
  return null;
}

/** 某插件的默认开关（清单里没登记的 id 视为关闭） */
export function pluginDefaultOn(id: string): boolean {
  const p = pluginById(id);
  return p !== null ? p.defaultOn : false;
}

export function pluginName(id: string): string {
  const p = pluginById(id);
  return p !== null ? p.name : id;
}

/** 某插件的默认固定状态（清单里没登记 / 没写 defaultPinned 的视为不固定） */
export function pluginDefaultPinned(id: string): boolean {
  const p = pluginById(id);
  return p !== null && p.defaultPinned === true;
}

/**
 * 该插件能否被固定到左侧图标栏。
 *
 * 判据就是 kind：只有「可打开」的插件才有一个能被固定指向的界面；panel 类插件
 * （如日志迷你地图）只是界面上一块常驻区域，没有「打开」这个动作，固定到图标栏
 * 无处可去 —— 它只能在插件中心里启用 / 停用。
 *
 * 这条规则只在这里定义一次，插件中心（要不要显示固定按钮）与图标栏（能不能出现
 * 这个图标）都调它，避免两处各写一遍 kind 判断而慢慢走偏。
 */
export function pluginCanPin(id: string): boolean {
  const p = pluginById(id);
  return p !== null && p.kind === PLUGIN_KIND_OPEN;
}

/** 有插件的分类（按 PLUGIN_CATEGORIES 的顺序）；空分类不返回，界面上不会出现空入口 */
export function pluginCategoriesInUse(): PluginCategory[] {
  return PLUGIN_CATEGORIES.filter((c: PluginCategory): boolean =>
    PLUGIN_LIST.some((p: PluginDef): boolean => p.category === c.id));
}

/** 某分类下的插件；传 PLUGIN_CAT_ALL 返回全部（「全部」不是真实分类，只是筛选条件） */
export function pluginsInCategory(cat: string): PluginDef[] {
  if (cat === PLUGIN_CAT_ALL) {
    return PLUGIN_LIST;
  }
  return PLUGIN_LIST.filter((p: PluginDef): boolean => p.category === cat);
}

/** 分类里还有几个插件（分类条上显示数量，省得点进去才知道是空的） */
export function pluginCategoryCount(cat: string): number {
  return pluginsInCategory(cat).length;
}

/**
 * 全默认状态下的启用 id。
 *
 * 用途是给 Index 的 @State pluginEnabledIds 做**初始值**，而不是留空数组：
 * 留空会让首帧与「存储层认为的状态」不一致 —— 工具栏图标先按「全停用」渲染，
 * 更要命的是万一读回那一步出问题（本轮就踩到了），界面会停在「全停用」，
 * 而用户一拨开关，enabledIds() 按默认值重算、三个插件会一起点亮。
 * 用默认值初始化后，即使读回失败，界面也与存储层的判断一致，不会出现这种跳变。
 */
export function defaultEnabledIds(): string[] {
  return PLUGIN_LIST.filter((p: PluginDef): boolean => p.defaultOn)
    .map((p: PluginDef): string => p.id);
}

/**
 * 全默认状态下固定在标题栏的插件 id。
 *
 * 与 defaultEnabledIds 同理，这是给 Index 的 @State pluginPinnedIds 做**初始值**：
 * 留空数组会让首帧（读回存储之前）少画图标、随后再补上 —— 就是一次可见的闪动。
 * 只按清单的 defaultPinned 算，用户自己取消固定后由存储层的覆盖项说了算。
 */
export function defaultPinnedIds(): string[] {
  return PLUGIN_LIST.filter((p: PluginDef): boolean =>
    p.defaultPinned === true && p.kind === PLUGIN_KIND_OPEN)
    .map((p: PluginDef): string => p.id);
}

/**
 * 插件开关状态。
 *
 * 存「覆盖项」而不是「全量快照」：全量快照会让「把某个插件的默认值改成 true」对老用户
 * 完全无效（他们的配置里躺着一个 false）。存覆盖项则空配置就等于全默认。
 *
 * 覆盖项用字符串数组（'<id>:1' / '<id>:0'）而非对象：ArkTS 下 JSON.parse 的结果转
 * 普通对象再遍历要绕一圈类型断言，字符串数组不必。
 */
export class PluginStore {
  private overrides: string[] = [];

  /** 从 JSON 恢复；空串 = 从未保存过 = 全部走默认值 */
  load(json: string): void {
    if (json.length === 0) {
      this.overrides = [];
      return;
    }
    try {
      this.overrides = JSON.parse(json) as string[];
    } catch (e) {
      // 配置损坏时回落到全默认，而不是让整个插件中心打不开
      this.overrides = [];
    }
  }

  isOn(id: string): boolean {
    const v = this.tagValue(id, ENABLE_ON_TAG, ENABLE_OFF_TAG);
    return v === null ? pluginDefaultOn(id) : v;
  }

  setOn(id: string, on: boolean): void {
    this.setTag(id, on, ENABLE_ON_TAG, ENABLE_OFF_TAG, pluginDefaultOn(id));
  }

  /** 是否已固定到标题栏那一排（没记过则取清单里的 defaultPinned） */
  isPinned(id: string): boolean {
    const v = this.tagValue(id, PIN_ON_TAG, PIN_OFF_TAG);
    return v === null ? pluginDefaultPinned(id) : v;
  }

  setPinned(id: string, on: boolean): void {
    // 与默认值相同就不落覆盖项（与 setOn 同一套路）：这样将来把某个插件改成
    // defaultPinned: true，对从没手动动过它的用户也能生效
    this.setTag(id, on, PIN_ON_TAG, PIN_OFF_TAG, pluginDefaultPinned(id));
  }

  /**
   * 标题栏那一排上应该出现哪些插件：**已固定 + 仍在启用 + 确实可打开**，三者同时成立。
   *
   * 三个条件在这里一次过滤完，是为了让规则只有一个执行点：
   *   · 「停用后图标必须消失」—— 否则栏上会留一个点了没反应的死图标；
   *   · 「不可打开的插件不能固定」—— panel 类插件的固定值即使被写进存储也进不来。
   * 于是 UI 侧（ActivityBar）只管照着这个列表画，不必各自再判一遍。
   */
  pinnedIds(): string[] {
    return PLUGIN_LIST.filter((p: PluginDef): boolean =>
      this.isPinned(p.id) && this.isOn(p.id) && p.kind === PLUGIN_KIND_OPEN)
      .map((p: PluginDef): string => p.id);
  }

  /** 当前启用中的插件 id 列表（供 UI 直接遍历判断） */
  enabledIds(): string[] {
    return PLUGIN_LIST.filter((p: PluginDef): boolean => this.isOn(p.id))
      .map((p: PluginDef): string => p.id);
  }


  toJson(): string {
    return JSON.stringify(this.overrides);
  }

  /** 取某一族标签的值（null = 没记过，调用方回落到默认值） */
  private tagValue(id: string, onTag: string, offTag: string): boolean | null {
    const drop = id + ':';
    for (const it of this.overrides) {
      if (!it.startsWith(drop)) {
        continue;
      }
      const rem = it.substring(drop.length);
      if (rem === onTag) {
        return true;
      }
      if (rem === offTag) {
        return false;
      }
    }
    return null;
  }

  private setTag(id: string, on: boolean, onTag: string, offTag: string, def: boolean): void {
    const drop = id + ':';
    // 只删自己这一族的标签：早先按 id 前缀一刀切，会把同 id 的另一族（固定/启用）一起抹掉
    const kept = this.overrides.filter((it: string): boolean => {
      if (!it.startsWith(drop)) {
        return true;
      }
      const rem = it.substring(drop.length);
      return rem !== onTag && rem !== offTag;
    });
    if (on !== def) {
      // 与默认不同才记；与默认相同就把覆盖项删掉（空配置 = 全默认）
      kept.push(drop + (on ? onTag : offTag));
    }
    this.overrides = kept;
  }
}
