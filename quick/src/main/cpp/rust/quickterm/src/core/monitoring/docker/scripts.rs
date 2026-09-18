/// 容器列表 + docker/compose 版本（监控栏轮询与 Docker 面板共用）。
///
/// `with_size` 为 false 时不下发 `--size`：该选项要求 docker 为每个容器统计可写层
/// 占用，是整条脚本里最贵的一步（路由器等弱机上常需数秒，正是拖慢轮询的主因）。
/// 监控栏只用到「运行/总数」和版本号，不需要尺寸，因此轮询走轻量版；
/// 只有 Docker 面板打开时才取完整数据。
pub fn docker_overview_script(docker: &str, with_size: bool) -> String {
    let size_col = if with_size { "\t{{.Size}}" } else { "" };
    // 实时占用段：与 --size 同一档，只在「完整采集」（Docker 面板 / 左侧容器页打开）时附带。
    // `docker stats --no-stream` 至少要两次采样才能算出 CPU 百分比，本身也是一处明显耗时
    // 的步骤；两段合用同一条 SSH 通道（一次 exec），不额外增加通道开关次数 ——
    // dropbear ≤2024.85 会在通道开/关交替时断言 abort，通道数是这条链路上的硬约束。
    let stats_block = if with_size {
        format!(
            "\n{docker} stats --no-stream --no-trunc --format \"CONTAINER_STATS\\t{{{{.ID}}}}\\t{{{{.CPUPerc}}}}\\t{{{{.MemUsage}}}}\\t{{{{.MemPerc}}}}\\t{{{{.NetIO}}}}\\t{{{{.BlockIO}}}}\\t{{{{.PIDs}}}}\" 2>/dev/null\n",
            docker = docker
        )
    } else {
        String::new()
    };
    format!(
        r#"sh -c '
info_error=$({docker} info 2>&1 >/dev/null)
info_status=$?
if [ "$info_status" -ne 0 ]; then
  printf "DOCKER_AVAILABLE\t0\n"
  printf "%s\n" "$info_error" | head -n 4 >&2
  if printf "%s\n" "$info_error" | grep -qi "permission denied"; then
    exit "$info_status"
  fi
  if [ "$info_status" -eq 127 ]; then
    printf "QUICKTERM_DOCKER_NOT_FOUND\n" >&2
    exit "$info_status"
  fi
  exit 0
fi

printf "DOCKER_AVAILABLE\t1\n"
version=$({docker} version --format "{{{{.Server.Version}}}}" 2>/dev/null || true)
version=$(printf "%s" "$version" | tr "\t\r\n" "   ")
printf "DOCKER_VERSION\t%s\n" "$version"

{docker} ps -a --no-trunc --format "CONTAINER\t{{{{.ID}}}}\t{{{{.Names}}}}\t{{{{.Image}}}}\t{{{{.Status}}}}\t{{{{.State}}}}\t{{{{.Ports}}}}\t{{{{.CreatedAt}}}}\t{{{{.Size}}}}" 2>/dev/null

{stats}
if {docker} compose version >/dev/null 2>&1; then
  printf "COMPOSE_AVAILABLE\t1\n"
else
  printf "COMPOSE_AVAILABLE\t0\n"
fi
'"#,
        stats = stats_block,
    )
}

pub fn docker_images_script(docker: &str) -> String {
    format!(
        r#"{docker} images --no-trunc --format "IMAGE\t{{{{.ID}}}}\t{{{{.Repository}}}}\t{{{{.Tag}}}}\t{{{{.Size}}}}\t{{{{.CreatedSince}}}}""#
    )
}

pub fn docker_volumes_script(docker: &str) -> String {
    format!(r#"{docker} volume ls --format "VOLUME\t{{{{.Driver}}}}\t{{{{.Name}}}}""#)
}

pub fn docker_networks_script(docker: &str) -> String {
    format!(
        r#"{docker} network ls --no-trunc --format "NETWORK\t{{{{.ID}}}}\t{{{{.Name}}}}\t{{{{.Driver}}}}\t{{{{.Scope}}}}""#
    )
}

pub fn docker_compose_projects_script(docker: &str) -> String {
    format!(
        r#"sh -c '
if ! {docker} compose version >/dev/null 2>&1; then
  exit 0
fi
{docker} compose ls --format json || true
'"#
    )
}

/// 分段标记：`config --services` 与 `ps` 两段各用一行标记包夹（见 split_compose_services_output）。
pub const DOCKER_COMPOSE_SERVICES_SEP: &str = "COMPOSE_SERVICES_SEP";

/// 单个 Compose 项目下的服务清单与各服务的容器。
///
/// 需要两条命令才能拼出完整视图，缺一不可：
///   · `config --services` 列出**声明**的服务 —— 还没起过容器的服务在 ps 里根本不出现；
///   · `ps -a` 给出每个服务实际有哪些容器，`-a` 不能省：不带它只看得到运行中的，
///     已退出的容器会凭空消失，而「容器挂了」正是用户展开项目时最想看到的。
///
/// 这里刻意 **不用 `sh -c '...'`** 包裹：project / files 来自远端输出，需要按字面量
/// 单引号引用（见 sh_quote_local），而 `sh -c '...'` 的外层单引号会与之冲突 ——
/// 与 docker_container_details_script 是同一处理方式。
pub fn docker_compose_services_script(docker: &str, project: &str, files: &str) -> String {
    // compose ls 回带的 ConfigFiles 是逗号分隔的绝对路径；多文件项目要把每个 -f 都带上，
    // 否则 `config --services` 读到的是残缺配置（override 里新增的服务会漏掉）。
    let file_args: String = files
        .split(',')
        .map(str::trim)
        .filter(|file| !file.is_empty())
        .map(|file| format!("-f {}", sh_quote_local(file)))
        .collect::<Vec<String>>()
        .join(" ");
    format!(
        "printf '{sep}\\n'; \
         {docker} compose -p {project} {files} config --services 2>/dev/null || true; \
         printf '{sep}\\n'; \
         {docker} compose -p {project} {files} ps -a --format json 2>/dev/null || true; \
         printf '\\n{sep}\\n'",
        sep = DOCKER_COMPOSE_SERVICES_SEP,
        docker = docker,
        project = sh_quote_local(project),
        files = file_args,
    )
}

pub const DOCKER_CONTAINER_DETAILS_INSPECT_BEGIN: &str = "INSPECT_JSON_BEGIN";
pub const DOCKER_CONTAINER_DETAILS_INSPECT_END: &str = "INSPECT_JSON_END";
pub const DOCKER_CONTAINER_DETAILS_STATS_BEGIN: &str = "CONTAINER_STATS_BEGIN";
pub const DOCKER_CONTAINER_DETAILS_STATS_END: &str = "CONTAINER_STATS_END";

pub fn docker_container_details_script(docker: &str, container_id: &str) -> String {
    format!(
        "printf '{inspect_begin}\\n'; \
         {docker} inspect {container_id} || exit $?; \
         printf '\\n{inspect_end}\\n'; \
         printf '{stats_begin}\\n'; \
         {docker} stats --no-stream --no-trunc --format \"CONTAINER_STATS\\t{{{{.ID}}}}\\t{{{{.CPUPerc}}}}\\t{{{{.MemUsage}}}}\\t{{{{.MemPerc}}}}\\t{{{{.NetIO}}}}\\t{{{{.BlockIO}}}}\\t{{{{.PIDs}}}}\" {container_id} 2>/dev/null || true; \
         printf '\\n{stats_end}\\n'",
        docker = docker,
        container_id = sh_quote_local(container_id),
        inspect_begin = DOCKER_CONTAINER_DETAILS_INSPECT_BEGIN,
        inspect_end = DOCKER_CONTAINER_DETAILS_INSPECT_END,
        stats_begin = DOCKER_CONTAINER_DETAILS_STATS_BEGIN,
        stats_end = DOCKER_CONTAINER_DETAILS_STATS_END,
    )
}

/// 容器日志流式跟随（`docker logs -f`，由 remote_exec 的常驻通道承载）。
///
/// 与一次性取日志（`--tail N`）不同，这条命令不会自己结束：
/// - 不做 `--tail all`：先补最近 tail 行再跟着长，首屏才有内容可看；
///   弱机上几十 MB 历史会把首帧拖成长时间白屏。
/// - 用 `exec` 让 docker 顶替掉 shell：停跟时客户端关通道，信号能直达 docker，
///   不留一个孤儿 shell 继续拉日志。
/// - `2>&1`：docker 把「容器已退出」这类信息写在 stderr，跟随时一并显示才连贯。
pub fn docker_logs_follow_script(
    docker: &str,
    container_id: &str,
    tail: usize,
    timestamps: bool,
) -> String {
    let stamps = if timestamps { " --timestamps" } else { "" };
    format!(
        "PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; \
         exec {docker} logs --tail {tail}{stamps} -f {container_id} 2>&1",
        docker = docker,
        tail = tail,
        stamps = stamps,
        container_id = sh_quote_local(container_id),
    )
}

fn sh_quote_local(value: &str) -> String {
    if value.is_empty() {
        return "''".to_string();
    }
    format!("'{}'", value.replace('\'', "'\"'\"'"))
}
