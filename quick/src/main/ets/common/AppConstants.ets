/**
 * 全局常量：与业务实体无关的纯配置。
 * 由 pages/Index.ets 抽出（MVVM 整改 P0），页面与组件共用。
 */

/**
 * hilog 业务域。
 * 保持 0x0000：hilog 会把应用的 0x0000 归一化到应用域（日志里显示为 A00000/com.yi.term），
 * 与原生层（Rust）保持一致。实测填入越过 16 位范围的值（如 0x0A0000）会导致日志被整片丢弃，
 * 真机排查时看不到本应用的任何输出——不要随意改大。
 */
export const DOMAIN = 0x0000;

/** RDP 右侧工具条（滑出面板）宽度（vp） */
export const RDP_SIDE_W = 112;

/**
 * AI 流式刷新：每 AI_FLUSH_MS 毫秒内的多次增量合并成一次 UI 更新。
 * 必须是「纯时间节流」。曾在这里额外加过「单批攒够 N 字符立即刷」的捷径，
 * 但服务端推流通常是每几毫秒一片小包，那条捷径会被反复命中，实际刷新率反而
 * 飙到每秒几十次 —— 长文本重排把主线程占满，现象就是整个弹窗连「停止生成 /
 * 关闭 / 右上角 X」都点不动。刷新频率必须只由时间决定。
 */
export const AI_FLUSH_MS: number = 200;

/**
 * 终端连接看门狗：ConnectingDialog 对用户承诺「最长等待 20 秒，超时将提示失败」。
 * 原生层在不可达地址上会受 TCP 重传超时影响，往往 75s 以上才有回执，
 * 必须由前端按承诺兜底，否则弹窗会长时间转圈。
 */
export const CONNECT_TIMEOUT_MS: number = 20000;
export const CONNECT_TIMEOUT_MSG: string = '连接超时：20 秒内未能建立连接';

/**
 * 会话配置无法下发原生层时的提示：私钥读取失败，或跳板机配置不可用
 * （跳板机会话被删除 / 非 SSH / 成环）。这类问题必须立刻失败，不能拖到看门狗超时。
 */
export const CONNECT_CONFIG_INVALID_MSG: string = '会话配置无效：请检查私钥路径与跳板机设置';

/**
 * 跳板机（ProxyJump）链的最大跳数。
 * 原生层按嵌套 proxy_jump 递归建链，这里兜住配置错误（环路 / 超长链）导致的无限递归。
 * 取值与 OpenSSH 的实际容忍度对齐，正常运维链路远达不到。
 */
export const MAX_PROXY_JUMP_DEPTH: number = 9;
