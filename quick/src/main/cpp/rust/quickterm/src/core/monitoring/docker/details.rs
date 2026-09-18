use super::parse::parse_percent;
use super::scripts::{
    DOCKER_CONTAINER_DETAILS_INSPECT_BEGIN, DOCKER_CONTAINER_DETAILS_INSPECT_END,
    DOCKER_CONTAINER_DETAILS_STATS_BEGIN, DOCKER_CONTAINER_DETAILS_STATS_END,
};
use super::types::{
    DockerContainerDetails, DockerContainerMount, DockerContainerNetwork, DockerContainerStats,
    DockerKeyValue, DockerPortMapping,
};

pub fn parse_docker_container_details_output(output: &str) -> DockerContainerDetails {
    let (inspect_raw, stats_raw) = split_container_details_output(output);
    let stats = parse_docker_stats_output(&stats_raw).into_iter().next();
    let mut details = parse_container_inspect_json(&inspect_raw);
    details.stats = stats;
    details
}

pub fn parse_docker_stats_output(output: &str) -> Vec<DockerContainerStats> {
    output
        .lines()
        .filter_map(|line| {
            let cols: Vec<&str> = line.split('\t').collect();
            (cols.first() == Some(&"CONTAINER_STATS") && cols.len() >= 8).then(|| {
                DockerContainerStats {
                    cpu_percent: parse_percent(cols[2]),
                    memory_usage: cols[3].to_string(),
                    memory_percent: parse_percent(cols[4]),
                    net_io: cols[5].to_string(),
                    block_io: cols[6].to_string(),
                    pids: cols[7].to_string(),
                }
            })
        })
        .collect()
}

fn split_container_details_output(output: &str) -> (String, String) {
    enum Section {
        None,
        Inspect,
        Stats,
    }

    let mut inspect = String::new();
    let mut stats = String::new();
    let mut section = Section::None;

    for line in output.lines() {
        match line {
            DOCKER_CONTAINER_DETAILS_INSPECT_BEGIN => {
                section = Section::Inspect;
                continue;
            }
            DOCKER_CONTAINER_DETAILS_INSPECT_END => {
                section = Section::None;
                continue;
            }
            DOCKER_CONTAINER_DETAILS_STATS_BEGIN => {
                section = Section::Stats;
                continue;
            }
            DOCKER_CONTAINER_DETAILS_STATS_END => {
                section = Section::None;
                continue;
            }
            _ => {}
        }

        match section {
            Section::Inspect => {
                inspect.push_str(line);
                inspect.push('\n');
            }
            Section::Stats => {
                stats.push_str(line);
                stats.push('\n');
            }
            Section::None => {}
        }
    }

    (inspect, stats)
}

fn parse_container_inspect_json(raw: &str) -> DockerContainerDetails {
    let Ok(value) = serde_json::from_str::<serde_json::Value>(raw.trim()) else {
        return DockerContainerDetails::default();
    };
    let Some(item) = value.as_array().and_then(|items| items.first()) else {
        return DockerContainerDetails::default();
    };

    let state = item.get("State").and_then(serde_json::Value::as_object);
    let config = item.get("Config").and_then(serde_json::Value::as_object);

    DockerContainerDetails {
        stats: None,
        started_at: state
            .and_then(|state| json_object_string_field(state, "StartedAt"))
            .unwrap_or("")
            .to_string(),
        finished_at: state
            .and_then(|state| json_object_string_field(state, "FinishedAt"))
            .unwrap_or("")
            .to_string(),
        restart_count: item
            .get("RestartCount")
            .and_then(serde_json::Value::as_u64)
            .unwrap_or(0),
        health: parse_health(state),
        restart_policy: parse_restart_policy(item),
        entrypoint: config
            .and_then(|config| json_object_command_field(config, "Entrypoint"))
            .unwrap_or_default(),
        command: config
            .and_then(|config| json_object_command_field(config, "Cmd"))
            .unwrap_or_default(),
        env: parse_env(config),
        labels: parse_labels(config),
        ports: parse_ports(item.get("NetworkSettings")),
        mounts: parse_container_mounts(item.get("Mounts")),
        networks: parse_container_networks(item.get("NetworkSettings")),
    }
}

/// 健康检查状态：`State.Health.Status`。未配置 HEALTHCHECK 时该字段不存在，返回空串。
fn parse_health(state: Option<&serde_json::Map<String, serde_json::Value>>) -> String {
    state
        .and_then(|state| state.get("Health"))
        .and_then(serde_json::Value::as_object)
        .and_then(|health| json_object_string_field(health, "Status"))
        .unwrap_or("")
        .to_string()
}

/// 重启策略：`HostConfig.RestartPolicy`。默认值 `no` 归一化为空串（等于「没配」），
/// 免得详情页对绝大多数容器都渲染一行无意义的 `no`。
/// `on-failure` 配上 MaximumRetryCount 时拼成 `on-failure:3`，与 docker inspect 的可读形式一致。
fn parse_restart_policy(item: &serde_json::Value) -> String {
    let Some(policy) = item
        .get("HostConfig")
        .and_then(serde_json::Value::as_object)
        .and_then(|host| host.get("RestartPolicy"))
        .and_then(serde_json::Value::as_object)
    else {
        return String::new();
    };

    let name = json_object_string_field(policy, "Name").unwrap_or("");
    if name.is_empty() || name == "no" {
        return String::new();
    }

    let retries = policy
        .get("MaximumRetryCount")
        .and_then(serde_json::Value::as_u64)
        .unwrap_or(0);
    if name == "on-failure" && retries > 0 {
        return format!("{}:{}", name, retries);
    }
    name.to_string()
}

/// 环境变量：`Config.Env` 是 `KEY=VALUE` 字符串数组。
/// 按**第一个** `=` 拆分 —— value 里可能自带 `=`（连接串、base64 等），用 splitn 才不会被截断。
fn parse_env(config: Option<&serde_json::Map<String, serde_json::Value>>) -> Vec<DockerKeyValue> {
    let Some(values) = config
        .and_then(|config| config.get("Env"))
        .and_then(serde_json::Value::as_array)
    else {
        return Vec::new();
    };

    let mut items: Vec<DockerKeyValue> = values
        .iter()
        .filter_map(serde_json::Value::as_str)
        .map(|entry| match entry.split_once('=') {
            Some((key, value)) => DockerKeyValue {
                key: key.to_string(),
                value: value.to_string(),
            },
            // 没有 `=` 的条目（罕见）整体当 key，值留空，至少不丢信息
            None => DockerKeyValue {
                key: entry.to_string(),
                value: String::new(),
            },
        })
        .collect();
    items.sort_by(|left, right| left.key.cmp(&right.key));
    items
}

/// Labels：`Config.Labels` 是对象。排序后返回，保证多轮采集顺序稳定（ForEach 的 key 才不会抖）。
fn parse_labels(config: Option<&serde_json::Map<String, serde_json::Value>>) -> Vec<DockerKeyValue> {
    let Some(labels) = config
        .and_then(|config| config.get("Labels"))
        .and_then(serde_json::Value::as_object)
    else {
        return Vec::new();
    };

    let mut items: Vec<DockerKeyValue> = labels
        .iter()
        .map(|(key, value)| DockerKeyValue {
            key: key.to_string(),
            value: value.as_str().unwrap_or("").to_string(),
        })
        .collect();
    items.sort_by(|left, right| left.key.cmp(&right.key));
    items
}

/// 端口映射：`NetworkSettings.Ports` 形如 `{"80/tcp":[{"HostIp":"0.0.0.0","HostPort":"8080"}]}`。
/// 值为 null 表示只在容器内暴露（EXPOSE）但未发布 —— 这种也保留一行，宿主侧留空，
/// 因为「容器开了哪些端口」本身就是用户要看的信息。
fn parse_ports(value: Option<&serde_json::Value>) -> Vec<DockerPortMapping> {
    let Some(ports) = value
        .and_then(|value| value.get("Ports"))
        .and_then(serde_json::Value::as_object)
    else {
        return Vec::new();
    };

    let mut items: Vec<DockerPortMapping> = Vec::new();
    for (container_port, bindings) in ports {
        match bindings.as_array() {
            Some(bindings) if !bindings.is_empty() => {
                for binding in bindings {
                    items.push(DockerPortMapping {
                        container_port: container_port.to_string(),
                        host_ip: json_string_field(binding, &["HostIp", "hostIp"])
                            .unwrap_or("")
                            .to_string(),
                        host_port: json_string_field(binding, &["HostPort", "hostPort"])
                            .unwrap_or("")
                            .to_string(),
                    });
                }
            }
            _ => items.push(DockerPortMapping {
                container_port: container_port.to_string(),
                host_ip: String::new(),
                host_port: String::new(),
            }),
        }
    }
    items.sort_by(|left, right| {
        left.container_port
            .cmp(&right.container_port)
            .then_with(|| left.host_port.cmp(&right.host_port))
    });
    items
}

fn parse_container_mounts(value: Option<&serde_json::Value>) -> Vec<DockerContainerMount> {
    value
        .and_then(serde_json::Value::as_array)
        .map(|items| {
            items
                .iter()
                .map(|item| DockerContainerMount {
                    kind: json_string_field(item, &["Type", "type"])
                        .unwrap_or("")
                        .to_string(),
                    source: json_string_field(item, &["Source", "source"])
                        .unwrap_or("")
                        .to_string(),
                    destination: json_string_field(item, &["Destination", "destination"])
                        .unwrap_or("")
                        .to_string(),
                    mode: json_string_field(item, &["Mode", "mode"])
                        .unwrap_or("")
                        .to_string(),
                    rw: item
                        .get("RW")
                        .and_then(serde_json::Value::as_bool)
                        .unwrap_or(false),
                })
                .collect()
        })
        .unwrap_or_default()
}

fn parse_container_networks(value: Option<&serde_json::Value>) -> Vec<DockerContainerNetwork> {
    let Some(networks) = value
        .and_then(|value| value.get("Networks"))
        .and_then(serde_json::Value::as_object)
    else {
        return Vec::new();
    };

    let mut items: Vec<DockerContainerNetwork> = networks
        .iter()
        .map(|(name, value)| DockerContainerNetwork {
            name: name.to_string(),
            ip_address: json_string_field(value, &["IPAddress", "GlobalIPv6Address"])
                .unwrap_or("")
                .to_string(),
        })
        .collect();
    items.sort_by(|left, right| left.name.cmp(&right.name));
    items
}

fn json_object_string_field<'a>(
    item: &'a serde_json::Map<String, serde_json::Value>,
    name: &str,
) -> Option<&'a str> {
    item.get(name).and_then(serde_json::Value::as_str)
}

fn json_object_command_field(
    item: &serde_json::Map<String, serde_json::Value>,
    name: &str,
) -> Option<String> {
    let value = item.get(name)?;
    if value.is_null() {
        return Some(String::new());
    }
    if let Some(value) = value.as_str() {
        return Some(value.to_string());
    }
    value.as_array().map(|items| {
        items
            .iter()
            .filter_map(serde_json::Value::as_str)
            .collect::<Vec<_>>()
            .join(" ")
    })
}

fn json_string_field<'a>(item: &'a serde_json::Value, names: &[&str]) -> Option<&'a str> {
    names
        .iter()
        .find_map(|name| item.get(*name).and_then(serde_json::Value::as_str))
}
