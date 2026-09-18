use super::types::{
    DockerContainer, DockerContainerStats, DockerImage, DockerNetwork, DockerVolume,
    RemoteDockerOverview,
};

/// 容器实时占用行（`docker stats --no-stream` 段，与容器列表由同一条脚本采集）。
/// 返回 (容器 ID, 占用)：ID 用于把占用贴回对应的容器行 —— 两次采集之间容器可能被删掉，
/// 按出现顺序对齐会整体错位，只有按 ID 匹配才安全。
pub fn parse_docker_stats_entries(output: &str) -> Vec<(String, DockerContainerStats)> {
    output
        .lines()
        .filter_map(|line| {
            let cols: Vec<&str> = line.split('\t').collect();
            (cols.first() == Some(&"CONTAINER_STATS") && cols.len() >= 8).then(|| {
                (
                    cols[1].to_string(),
                    DockerContainerStats {
                        cpu_percent: parse_percent(cols[2]),
                        memory_usage: cols[3].to_string(),
                        memory_percent: parse_percent(cols[4]),
                        net_io: cols[5].to_string(),
                        block_io: cols[6].to_string(),
                        pids: cols[7].to_string(),
                    },
                )
            })
        })
        .collect()
}

/// 容器 ID 对齐：`docker ps --no-trunc` 与 `docker stats --no-trunc` 都回全长 ID，
/// 正常情况直接相等；保留前缀匹配以兼容只回短 ID 的引擎/版本。
fn docker_id_matches(left: &str, right: &str) -> bool {
    !left.is_empty() && !right.is_empty() && (left == right || left.starts_with(right) || right.starts_with(left))
}

pub fn parse_docker_overview_output(output: &str) -> RemoteDockerOverview {
    let mut overview = RemoteDockerOverview::default();

    for line in output.lines() {
        let cols: Vec<&str> = line.split('\t').collect();
        if cols.is_empty() {
            continue;
        }

        match cols[0] {
            "DOCKER_AVAILABLE" if cols.len() >= 2 => {
                overview.available = cols[1] == "1";
            }
            "DOCKER_VERSION" if cols.len() >= 2 => {
                overview.version = cols[1].to_string();
            }
            "COMPOSE_AVAILABLE" if cols.len() >= 2 => {
                overview.compose_available = cols[1] == "1";
            }
            // 轻量采集不带 --size，Size 列会整体缺失，此处按空串处理（UI 侧空串不渲染）
            "CONTAINER" if cols.len() >= 8 => overview.containers.push(DockerContainer {
                id: cols[1].to_string(),
                name: cols[2].to_string(),
                image: cols[3].to_string(),
                status: cols[4].to_string(),
                state: cols[5].to_string(),
                ports: cols[6].to_string(),
                created_at: cols[7].to_string(),
                size: cols.get(8).map(|size| size.to_string()).unwrap_or_default(),
                stats: None,
            }),
            _ => {}
        }
    }

    // 实时占用：把 CONTAINER_STATS 段按 ID 贴回对应的容器行。
    // 已停止的容器不会出现在 stats 输出里，这些行保持 None，UI 侧据此不渲染占用。
    let stats = parse_docker_stats_entries(output);
    if !stats.is_empty() {
        for container in &mut overview.containers {
            if let Some((_, stat)) = stats
                .iter()
                .find(|(id, _)| docker_id_matches(&container.id, id))
            {
                container.stats = Some(stat.clone());
            }
        }
    }

    overview
}

pub(super) fn parse_percent(value: &str) -> f64 {
    value.trim().trim_end_matches('%').parse().unwrap_or(0.0)
}

pub fn parse_docker_images_output(output: &str) -> Vec<DockerImage> {
    output
        .lines()
        .filter_map(|line| {
            let cols: Vec<&str> = line.split('\t').collect();
            (cols.first() == Some(&"IMAGE") && cols.len() >= 6).then(|| DockerImage {
                id: cols[1].to_string(),
                repository: cols[2].to_string(),
                tag: cols[3].to_string(),
                size: cols[4].to_string(),
                created_since: cols[5].to_string(),
            })
        })
        .collect()
}

pub fn parse_docker_volumes_output(output: &str) -> Vec<DockerVolume> {
    output
        .lines()
        .filter_map(|line| {
            let cols: Vec<&str> = line.split('\t').collect();
            (cols.first() == Some(&"VOLUME") && cols.len() >= 3).then(|| DockerVolume {
                driver: cols[1].to_string(),
                name: cols[2].to_string(),
            })
        })
        .collect()
}

pub fn parse_docker_networks_output(output: &str) -> Vec<DockerNetwork> {
    output
        .lines()
        .filter_map(|line| {
            let cols: Vec<&str> = line.split('\t').collect();
            (cols.first() == Some(&"NETWORK") && cols.len() >= 5).then(|| DockerNetwork {
                id: cols[1].to_string(),
                name: cols[2].to_string(),
                driver: cols[3].to_string(),
                scope: cols[4].to_string(),
            })
        })
        .collect()
}
