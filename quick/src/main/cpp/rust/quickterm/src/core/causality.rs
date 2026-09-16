//! 进程因果链（溯源）采集。
//!
//! 回答的是「这个进程为什么会存在」：从目标 PID 沿父进程一路向上走到 init，
//! 给出链上每一步的身份 / 状态 / 存活时长 / 启动来源（sshd、cron、容器、终端复用器…），
//! 以及一批只依赖已取到事实的风险提示。
//!
//! 设计取向与 `monitoring/docker` 一致：远端只负责取原始事实（纯 `/proc` + POSIX sh），
//! 所有释义（时长格式化、状态文字、告警判定）都放在 Rust 纯函数里，
//! 以便脱离 SSH 用固定 fixture 做单元测试。
//!
//! 为什么不内置 witr 这类外部二进制：目标机里有相当一部分是 OpenWrt / iStoreOS，
//! 它们既没有对应的发行包，也不一定有可写且可执行的落盘位置；而 `/proc` 在 Linux 上恒在，
//! 纯 shell 的覆盖面反而更宽，也与本项目既有采集脚本保持同一套依赖约束。

use serde::Serialize;

/// 采集脚本，`{pid}` 为占位符（调用方校验为十进制数字后替换，见 [`causality_script`]）。
///
/// 输出是制表符分隔的行协议，解析见 [`parse_causality_output`]：
///
/// ```text
/// QT_NODE  <pid> <ppid> <user> <state> <age_sec|-> <rss_kb|-> <kind> <command>
/// QT_FACT  <name> <value>
/// QT_WARN  <level> <text>          level = danger | warn | info
/// QT_META  <degraded:0|1>
/// QT_REASON <text>                 仅未找到目标进程时出现
/// QT_END
/// ```
///
/// 脚本长度不设上限：超过 4096 字节时 `exec_ssh_session_command` 会自动改走
/// `sh -s` + stdin（见 `core::remote_exec` 中关于 dropbear 命令长度缺陷的说明）。
pub const CAUSALITY_SCRIPT: &str = r##"LC_ALL=C; export LC_ALL
P={pid}
PROC=/proc
case "$P" in ''|*[!0-9]*) printf 'QT_REASON\t非法 PID\nQT_END\n'; exit 0;; esac
if [ ! -d "$PROC/$P" ]; then
  printf 'QT_REASON\t进程不存在或已退出\nQT_END\n'
  exit 0
fi

# stat 的 comm 字段可能含空格与右括号，故用贪婪匹配一路吃到最后一个 ") "，
# 其后的字段整体左移两位：原始 state(3) -> 1、ppid(4) -> 2、starttime(22) -> 20。
stat_rest() { sed 's/^[^ ]* (.*) //' "$PROC/$1/stat" 2>/dev/null; }
field() { stat_rest "$1" | awk -v i="$2" '{print $i; exit}'; }

HZ=$(getconf CLK_TCK 2>/dev/null)
case "$HZ" in ''|*[!0-9]*) HZ=100;; esac
UP=$(cut -d. -f1 "$PROC/uptime" 2>/dev/null)
ME=$(id -u 2>/dev/null)
case "$ME" in ''|*[!0-9]*) ME=-1;; esac

# 一次 awk 同时取 UID 与 VmRSS：弱机上 fork 才是主要开销，能少一次就少一次
uid_rss() {
  awk '/^Uid:/{u=$2} /^VmRSS:/{r=$2} END{if(u=="")u="-"; if(r=="")r="-"; print u, r}' \
    "$PROC/$1/status" 2>/dev/null
}
uname_of() {
  case "$1" in ''|*[!0-9]*) echo '-'; return;; esac
  N=$(awk -F: -v u="$1" '$3==u{print $1; exit}' /etc/passwd 2>/dev/null)
  if [ -n "$N" ]; then echo "$N"; else echo "#$1"; fi
}
# 进程已存活秒数：starttime(时钟滴答) 换算成开机后秒数，再用开机时长相减
age_of() {
  [ -n "$UP" ] || { echo '-'; return; }
  S=$(field "$1" 20)
  case "$S" in ''|*[!0-9]*) echo '-'; return;; esac
  A=$(( UP - S / HZ ))
  [ "$A" -lt 0 ] && A=0
  echo "$A"
}
cmd_of() {
  C=$(tr '\0' ' ' < "$PROC/$1/cmdline" 2>/dev/null)
  C=${C% }
  if [ -n "$C" ]; then echo "$C"; return; fi
  N=$(cat "$PROC/$1/comm" 2>/dev/null)
  if [ -n "$N" ]; then echo "[$N]"; else echo '?'; fi
}
# 启动来源判定：容器标记优先（cgroup 不会骗人），再看进程名，最后按是否已被 init 收养兜底
kind_of() {
  case "$(cat "$PROC/$1/cgroup" 2>/dev/null)" in
    *docker*|*kubepods*|*containerd*|*lxc*) echo container; return;;
  esac
  case "$(cat "$PROC/$1/comm" 2>/dev/null)" in
    systemd|init) echo init; return;;
    sshd|dropbear) echo ssh; return;;
    crond|cron) echo cron; return;;
    tmux*|screen*) echo multiplexer; return;;
    sh|bash|zsh|ash|dash|fish) echo shell; return;;
  esac
  [ "$2" = 1 ] && { echo orphan; return; }
  echo proc
}

CUR=$P
I=0
FIRST=''
TUID=''
TAGE=''
TRSS=''
TKIND=''
DEG=0
HAS_SSH=0
ADOPTED=0
REACHED1=0
while [ -n "$CUR" ] && [ "$CUR" != 0 ] && [ "$I" -lt 24 ]; do
  PP=$(field "$CUR" 2)
  ST=$(field "$CUR" 1)
  [ -z "$PP" ] && PP=0
  [ -z "$ST" ] && ST=?
  AC=$(age_of "$CUR")
  UR=$(uid_rss "$CUR")
  NU=${UR%% *}
  RS=${UR##* }
  KD=$(kind_of "$CUR" "$PP")
  printf 'QT_NODE\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$CUR" "$PP" "$(uname_of "$NU")" "$ST" "$AC" "$RS" "$KD" "$(cmd_of "$CUR")"
  if [ "$CUR" = "$P" ]; then FIRST=$ST; TUID=$NU; TAGE=$AC; TRSS=$RS; TKIND=$KD; fi
  [ "$KD" = ssh ] && HAS_SSH=1
  [ "$CUR" = 1 ] && REACHED1=1
  [ "$PP" = 1 ] && [ "$CUR" != 1 ] && ADOPTED=1
  if [ "$NU" != "-" ] && [ "$ME" != "-1" ] && [ "$ME" != 0 ] && [ "$NU" != "$ME" ]; then
    DEG=1
  fi
  [ "$PP" = 0 ] && break
  [ "$PP" = "$CUR" ] && break
  CUR=$PP
  I=$(( I + 1 ))
done

CWD=$(readlink "$PROC/$P/cwd" 2>/dev/null)
printf 'QT_FACT\tcwd\t%s\n' "$CWD"
printf 'QT_FACT\texe\t%s\n' "$(readlink "$PROC/$P/exe" 2>/dev/null)"

# 以下告警全部基于上面已经取到的事实，不做任何猜测
case "$FIRST" in
  Z*) printf 'QT_WARN\tdanger\t僵尸进程：已退出但父进程尚未回收，只占用 PID 名额\n';;
  T*) printf 'QT_WARN\twarn\t进程处于停止状态（T），不参与调度\n';;
  D*) printf 'QT_WARN\twarn\t不可中断睡眠（D），通常阻塞在磁盘或网络 IO\n';;
esac
[ "$TUID" = 0 ] && printf 'QT_WARN\tdanger\t以 root 身份运行，权限过高\n'
case "$TAGE" in
  ''|*[!0-9]*) ;;
  *) [ "$TAGE" -ge 7776000 ] && printf 'QT_WARN\tinfo\t已持续运行 %s 天，远早于当前内核与配置版本\n' "$(( TAGE / 86400 ))";;
esac
case "$TRSS" in
  ''|*[!0-9]*) ;;
  *) [ "$TRSS" -ge 1048576 ] && printf 'QT_WARN\twarn\t常驻内存已达 %s MB\n' "$(( TRSS / 1024 ))";;
esac
[ "$TKIND" = container ] && printf 'QT_WARN\tinfo\t该进程位于容器内，宿主侧的完整因果链需在宿主机上查看\n'
[ "$HAS_SSH" = 1 ] && printf 'QT_WARN\tinfo\t链上存在 sshd：该进程源自一次 SSH 登录会话\n'
[ "$ADOPTED" = 1 ] && printf 'QT_WARN\tinfo\t父进程已退出，该进程被 init 收养（原始启动者已不在链上）\n'
[ "$REACHED1" = 0 ] && printf 'QT_WARN\tinfo\t祖先链未追溯到 init：可能处于容器或 PID 命名空间中\n'
[ "$DEG" = 1 ] && printf 'QT_WARN\tinfo\t非 root 权限：其他用户进程的工作目录与环境变量不可见\n'
if [ -z "$CWD" ] && [ "$TUID" != "$ME" ]; then
  printf 'QT_WARN\tinfo\t无法读取工作目录（权限不足）\n'
fi
# 环境变量里的 LD_PRELOAD 属于典型的库注入信号，读得到才提示（读不到静默跳过）
ENV=$(tr '\0' '\n' < "$PROC/$P/environ" 2>/dev/null | grep -E '^LD_(PRELOAD|LIBRARY_PATH)=' | head -n 2)
if [ -n "$ENV" ]; then
  printf 'QT_WARN\twarn\t环境变量含库注入项：%s\n' "$(printf '%s' "$ENV" | tr '\n' ' ')"
fi

printf 'QT_META\t%s\n' "$DEG"
printf 'QT_END\n'
exit 0
"##;

/// 把占位符替换为已校验的数字 PID。
pub fn causality_script(pid: u32) -> String {
    CAUSALITY_SCRIPT.replace("{pid}", &pid.to_string())
}

/// 链上的一个进程。
#[derive(Debug, Clone, Serialize, Default, PartialEq)]
pub struct CausalityNode {
    pub pid: u32,
    pub ppid: u32,
    pub user: String,
    /// 原始 stat 状态字符（R / S / D / Z / T…）
    pub state: String,
    /// 状态中文释义
    pub state_text: String,
    /// 已存活秒数，0 表示未知
    pub age_seconds: u64,
    pub age_text: String,
    pub rss_kb: u64,
    pub rss_text: String,
    /// 机器码：init | ssh | cron | container | multiplexer | shell | orphan | proc
    pub kind: String,
    pub kind_text: String,
    pub command: String,
    /// 是否为本次查询的目标进程
    pub is_target: bool,
}

/// 风险提示，level = danger | warn | info。
#[derive(Debug, Clone, Serialize, Default, PartialEq)]
pub struct CausalityWarning {
    pub level: String,
    pub text: String,
}

/// 一次溯源查询的完整结果。
#[derive(Debug, Clone, Serialize, Default, PartialEq)]
pub struct CausalityReport {
    /// 是否解析出链节点（目标进程已退出时为 false）
    pub found: bool,
    /// 是否因权限不足而降级（非 root 且链上存在其他用户的进程）
    pub degraded: bool,
    pub pid: u32,
    /// 由根到目标排序（脚本自目标向上走，此处反转成更符合阅读习惯的顺序）
    pub nodes: Vec<CausalityNode>,
    pub warnings: Vec<CausalityWarning>,
    pub cwd: String,
    pub exe: String,
    /// found == false 时的原因
    pub reason: String,
}

/// 解析采集脚本的输出。纯函数：不依赖系统状态，可直接用 fixture 做单测。
pub fn parse_causality_output(pid: u32, stdout: &str) -> CausalityReport {
    let mut report = CausalityReport { pid, ..Default::default() };
    for raw in stdout.lines() {
        let line = raw.trim_end_matches('\r');
        if line.is_empty() {
            continue;
        }
        let mut cols = line.splitn(9, '\t');
        let tag = match cols.next() {
            Some(tag) => tag,
            None => continue,
        };
        match tag {
            "QT_NODE" => {
                // 命令行本身可能带制表符，故用 splitn(9) 让最后一列吞下剩余内容
                let mut node = CausalityNode {
                    pid: cols.next().unwrap_or("0").trim().parse().unwrap_or(0),
                    ppid: cols.next().unwrap_or("0").trim().parse().unwrap_or(0),
                    user: cols.next().unwrap_or("-").to_string(),
                    state: cols.next().unwrap_or("-").to_string(),
                    age_seconds: cols.next().unwrap_or("-").trim().parse().unwrap_or(0),
                    rss_kb: cols.next().unwrap_or("-").trim().parse().unwrap_or(0),
                    kind: cols.next().unwrap_or("proc").to_string(),
                    command: cols.next().unwrap_or("").to_string(),
                    ..Default::default()
                };
                node.state_text = state_text(&node.state);
                node.age_text = format_age(node.age_seconds);
                node.rss_text = format_rss(node.rss_kb);
                node.kind_text = kind_text(&node.kind).to_string();
                node.is_target = node.pid == pid;
                report.nodes.push(node);
            }
            "QT_FACT" => {
                let name = cols.next().unwrap_or("");
                let value = cols.next().unwrap_or("");
                match name {
                    "cwd" => report.cwd = value.to_string(),
                    "exe" => report.exe = value.to_string(),
                    _ => {}
                }
            }
            "QT_WARN" => {
                let level = cols.next().unwrap_or("info").to_string();
                let text = cols.next().unwrap_or("").to_string();
                if !text.is_empty() {
                    report.warnings.push(CausalityWarning { level, text });
                }
            }
            "QT_META" => report.degraded = cols.next().unwrap_or("0").trim() == "1",
            "QT_REASON" => report.reason = cols.next().unwrap_or("").to_string(),
            _ => {}
        }
    }
    // 脚本自目标向上收集，反转为「根 -> 目标」，界面从 init 往下列更好读
    report.nodes.reverse();
    report.found = !report.nodes.is_empty();
    if !report.found && report.reason.is_empty() {
        report.reason = "远端未返回因果链数据（可能缺少 /proc 或进程已退出）".to_string();
    }
    report
}

/// 存活时长的人类可读形式。
pub fn format_age(seconds: u64) -> String {
    if seconds == 0 {
        return "-".to_string();
    }
    if seconds < 60 {
        return format!("{} 秒", seconds);
    }
    if seconds < 3600 {
        return format!("{} 分钟", seconds / 60);
    }
    if seconds < 86400 {
        let hours = seconds / 3600;
        let minutes = (seconds % 3600) / 60;
        return if minutes == 0 {
            format!("{} 小时", hours)
        } else {
            format!("{} 小时 {} 分钟", hours, minutes)
        };
    }
    let days = seconds / 86400;
    let hours = (seconds % 86400) / 3600;
    if hours == 0 {
        format!("{} 天", days)
    } else {
        format!("{} 天 {} 小时", days, hours)
    }
}

/// 常驻内存的人类可读形式。
pub fn format_rss(kb: u64) -> String {
    if kb == 0 {
        return "-".to_string();
    }
    if kb < 1024 {
        return format!("{} KB", kb);
    }
    if kb < 1024 * 1024 {
        return format!("{} MB", kb / 1024);
    }
    format!("{:.1} GB", kb as f64 / 1048576.0)
}

fn state_text(state: &str) -> String {
    match state.chars().next().unwrap_or('?') {
        'R' => "运行中".to_string(),
        'S' => "可中断睡眠".to_string(),
        'D' => "不可中断睡眠（IO 等待）".to_string(),
        'Z' => "僵尸".to_string(),
        'T' | 't' => "已停止".to_string(),
        'I' => "内核空闲线程".to_string(),
        'X' | 'x' => "已退出".to_string(),
        _ => "未知".to_string(),
    }
}

fn kind_text(kind: &str) -> &'static str {
    match kind {
        "init" => "系统初始化",
        "ssh" => "SSH 登录",
        "cron" => "计划任务",
        "container" => "容器",
        "multiplexer" => "终端复用",
        "shell" => "Shell",
        "orphan" => "已脱离父进程",
        _ => "普通进程",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 目标 1200 是 root 跑的守护进程，直接挂在 init 下（父进程已退出）。
    const SAMPLE: &str = concat!(
        "QT_NODE\t1200\t900\troot\tS\t3600\t20480\torphan\t/usr/bin/mydaemon --serve\n",
        "QT_NODE\t900\t1\troot\tSs\t90000\t1024\tinit\t/sbin/init\n",
        "QT_FACT\tcwd\t/var/lib/mydaemon\n",
        "QT_FACT\texe\t/usr/bin/mydaemon\n",
        "QT_WARN\tdanger\t以 root 身份运行，权限过高\n",
        "QT_WARN\tinfo\t链上存在 sshd：该进程源自一次 SSH 登录会话\n",
        "QT_META\t0\n",
        "QT_END\n",
    );

    #[test]
    fn script_substitutes_pid() {
        let script = causality_script(4321);
        assert!(script.contains("P=4321"));
        assert!(!script.contains("{pid}"));
    }

    #[test]
    fn parses_chain_root_to_target() {
        let report = parse_causality_output(1200, SAMPLE);
        assert!(report.found);
        assert!(!report.degraded);
        assert_eq!(report.nodes.len(), 2);
        // 脚本自目标向上采集，解析后应反转为「根 -> 目标」
        assert_eq!(report.nodes[0].pid, 900);
        assert_eq!(report.nodes[1].pid, 1200);
        assert!(report.nodes[1].is_target);
        assert!(!report.nodes[0].is_target);
        assert_eq!(report.nodes[0].kind_text, "系统初始化");
        assert_eq!(report.nodes[1].kind_text, "已脱离父进程");
    }

    #[test]
    fn parses_facts_and_warnings() {
        let report = parse_causality_output(1200, SAMPLE);
        assert_eq!(report.cwd, "/var/lib/mydaemon");
        assert_eq!(report.exe, "/usr/bin/mydaemon");
        assert_eq!(report.warnings.len(), 2);
        assert_eq!(report.warnings[0].level, "danger");
        assert_eq!(report.warnings[1].text, "链上存在 sshd：该进程源自一次 SSH 登录会话");
    }

    #[test]
    fn node_derives_display_fields() {
        let report = parse_causality_output(1200, SAMPLE);
        let target = &report.nodes[1];
        assert_eq!(target.user, "root");
        assert_eq!(target.state, "S");
        assert_eq!(target.state_text, "可中断睡眠");
        assert_eq!(target.age_seconds, 3600);
        assert_eq!(target.age_text, "1 小时");
        assert_eq!(target.rss_kb, 20480);
        assert_eq!(target.rss_text, "20 MB");
        assert_eq!(target.command, "/usr/bin/mydaemon --serve");
        // 未知字段（'-'）解析为 0 并显示为 '-'
        assert_eq!(report.nodes[0].age_text, "1 天 1 小时");
    }

    #[test]
    fn command_keeps_embedded_tabs() {
        let out = "QT_NODE\t42\t1\tu\tR\t10\t100\tproc\t/a\tb\nQT_END\n";
        let report = parse_causality_output(42, out);
        assert_eq!(report.nodes[0].command, "/a\tb");
    }

    #[test]
    fn unknown_numeric_fields_fall_back_to_zero() {
        let out = "QT_NODE\t42\t1\tu\tR\t-\t-\tproc\tx\nQT_META\t1\nQT_END\n";
        let report = parse_causality_output(42, out);
        assert!(report.found);
        assert!(report.degraded);
        assert_eq!(report.nodes[0].age_seconds, 0);
        assert_eq!(report.nodes[0].age_text, "-");
        assert_eq!(report.nodes[0].rss_text, "-");
    }

    #[test]
    fn exited_process_reports_reason() {
        let out = "QT_REASON\t进程不存在或已退出\nQT_END\n";
        let report = parse_causality_output(999, out);
        assert!(!report.found);
        assert!(report.nodes.is_empty());
        assert_eq!(report.reason, "进程不存在或已退出");
    }

    #[test]
    fn empty_output_gets_default_reason() {
        let report = parse_causality_output(999, "");
        assert!(!report.found);
        assert!(report.reason.contains("未返回因果链数据"));
    }

    #[test]
    fn formats_age_buckets() {
        assert_eq!(format_age(0), "-");
        assert_eq!(format_age(45), "45 秒");
        assert_eq!(format_age(600), "10 分钟");
        assert_eq!(format_age(3600), "1 小时");
        assert_eq!(format_age(3660), "1 小时 1 分钟");
        assert_eq!(format_age(86400), "1 天");
        assert_eq!(format_age(90000), "1 天 1 小时");
    }

    #[test]
    fn formats_rss_buckets() {
        assert_eq!(format_rss(0), "-");
        assert_eq!(format_rss(512), "512 KB");
        assert_eq!(format_rss(2048), "2 MB");
        assert_eq!(format_rss(1024 * 1024 * 2), "2.0 GB");
    }

    #[test]
    fn maps_state_characters() {
        assert_eq!(state_text("Z"), "僵尸");
        assert_eq!(state_text("T"), "已停止");
        assert_eq!(state_text("t"), "已停止");
        assert_eq!(state_text(""), "未知");
    }
}
