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
export const PLUGIN_BATCH_EXEC: string = 'batch-exec';
export const PLUGIN_SNIPPETS: string = 'snippets';
export const PLUGIN_SSH_KEYS: string = 'ssh-keys';

// 持久化键（uiprefs 库内）
export const PLUGIN_PREF_KEY: string = 'plugins';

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
  kind: string;
  // 所属分类（PLUGIN_CATEGORIES 里的 id）
  category: string;
  defaultOn: boolean;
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
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OVERVIEW,
    defaultOn: true,
  },
  {
    id: PLUGIN_DOCKER,
    name: '容器管理',
    desc: '查看容器列表、资源占用与日志，并做启停等操作。',
    icon: $r('app.media.ic_docker'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_OVERVIEW,
    defaultOn: true,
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
    id: PLUGIN_SSH_KEYS,
    name: 'SSH 密钥',
    desc: '生成 / 导入密钥，查看公钥，一键装到服务器。',
    icon: $r('sys.symbol.key'),
    kind: PLUGIN_KIND_OPEN,
    category: PLUGIN_CAT_SECURITY,
    defaultOn: true,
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
    const tag = this.findTag(id);
    if (tag === null) {
      return pluginDefaultOn(id);
    }
    return tag.substring(id.length + 1) === '1';
  }

  setOn(id: string, on: boolean): void {
    const kept = this.overrides.filter((it: string): boolean => !it.startsWith(id + ':'));
    if (on !== pluginDefaultOn(id)) {
      // 与默认不同才记；与默认相同就把覆盖项删掉
      kept.push(id + (on ? ':1' : ':0'));
    }
    this.overrides = kept;
  }

  /** 当前启用中的插件 id 列表（供 UI 直接遍历判断） */
  enabledIds(): string[] {
    return PLUGIN_LIST.filter((p: PluginDef): boolean => this.isOn(p.id))
      .map((p: PluginDef): string => p.id);
  }


  toJson(): string {
    return JSON.stringify(this.overrides);
  }

  private findTag(id: string): string | null {
    for (const it of this.overrides) {
      if (it.startsWith(id + ':')) {
        return it;
      }
    }
    return null;
  }
}
