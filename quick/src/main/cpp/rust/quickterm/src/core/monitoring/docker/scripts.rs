/// 容器列表 + docker/compose 版本（监控栏轮询与 Docker 面板共用）。
///
/// `with_size` 为 false 时不下发 `--size`：该选项要求 docker 为每个容器统计可写层
/// 占用，是整条脚本里最贵的一步（路由器等弱机上常需数秒，正是拖慢轮询的主因）。
/// 监控栏只用到「运行/总数」和版本号，不需要尺寸，因此轮询走轻量版；
/// 只有 Docker 面板打开时才取完整数据。
pub fn docker_overview_script(docker: &str, with_size: bool) -> String {
    let size_col = if with_size { "\t{{.Size}}" } else { "" };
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

if {docker} compose version >/dev/null 2>&1; then
  printf "COMPOSE_AVAILABLE\t1\n"
else
  printf "COMPOSE_AVAILABLE\t0\n"
fi
'"#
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

fn sh_quote_local(value: &str) -> String {
    if value.is_empty() {
        return "''".to_string();
    }
    format!("'{}'", value.replace('\'', "'\"'\"'"))
}
