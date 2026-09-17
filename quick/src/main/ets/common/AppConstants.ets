/**
 * 全局常量：与业务实体无关的纯配置。
 * 由 pages/Index.ets 抽出（MVVM 整改 P0），页面与组件共用。
 */

/**
 * hilog 业务域。
 * 注意：原先用的 0x0000 会被 hilog 静默丢弃（`hilog -x | grep <tag>` 抓不到任何本应用日志），
 * 导致线上/真机问题无法定位；这里改用应用私有域 0x0A0000，日志可正常抓取。
 */
export const DOMAIN = 0x0A0000;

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
