use serde::Serialize;
use std::collections::HashMap;

#[derive(Debug, Clone, Serialize, Default, PartialEq)]
pub struct RemoteGpuOverview {
    pub available: bool,
    pub driver_version: String,
    pub cuda_version: String,
    /// 远端内核架构（uname -m，如 aarch64 / x86_64）。
    /// 前端据此判断是否 ARM 平台：ARM 的核显多是 SoC 平台设备，数据源比 x86 少。
    pub arch: String,
    /// ARM 平台上是否装有 inxi：没装时前端提示「安装 inxi 可补齐核显数据」。
    pub inxi_available: bool,
    pub gpus: Vec<RemoteGpu>,
    pub processes: Vec<RemoteGpuProcess>,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct RemoteGpu {
    pub index: u32,
    pub uuid: String,
    pub name: String,
    /// 厂商展示名（NVIDIA / Intel / AMD / ARM / Qualcomm / Rockchip …）。
    pub vendor: String,
    /// 是否为核显（集成显卡）：显存与系统内存共享（UMA），
    /// 前端据此把显存栏标注成「共享内存」。
    pub integrated: bool,
    pub temperature_c: Option<f64>,
    pub utilization_gpu_percent: Option<f64>,
    pub utilization_memory_percent: Option<f64>,
    pub memory_total_mb: u64,
    pub memory_used_mb: u64,
    pub memory_free_mb: u64,
    pub power_draw_w: Option<f64>,
    pub power_limit_w: Option<f64>,
    pub fan_speed_percent: Option<f64>,
    pub pstate: String,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct RemoteGpuProcess {
    pub gpu_uuid: String,
    pub gpu_index: Option<u32>,
    pub pid: u32,
    pub process_name: String,
    pub used_memory_mb: u64,
}

pub const GPU_OVERVIEW_SCRIPT: &str = r#"sh -s <<'QUICKTERM_GPU_SCRIPT'
LC_ALL=C
export LC_ALL

# 架构与 inxi：ARM 上的核显基本是 SoC 平台设备（设备树名字 + 驱动名），
# 型号只有 inxi（走 OpenGL renderer）能给准；x86 有 lspci，不额外依赖 inxi。
qk_arch=$(uname -m 2>/dev/null)
qk_arm=0
case "$qk_arch" in
  aarch64|arm64|armv7l|armv6l|armv8l|arm) qk_arm=1 ;;
esac

qk_inxi=0
qk_inxi_out=""
if [ "$qk_arm" = "1" ] && command -v inxi >/dev/null 2>&1; then
  qk_inxi=1
  qk_inxi_out=$(inxi -G -c 0 2>/dev/null)
fi

# 依次读出第一个可读文件的原始内容（去掉尾部换行），全部失败返回 1
# 注意：POSIX sh 没有局部变量，函数内一律用 qk_ 前缀，避免污染调用方的循环变量。
qk_read() {
  for qk_f in "$@"; do
    if [ -r "$qk_f" ]; then
      qk_v=$(cat "$qk_f" 2>/dev/null)
      if [ -n "$qk_v" ]; then
        printf "%s" "$qk_v"
        return 0
      fi
    fi
  done
  return 1
}

# PCI vendor id -> 厂商展示名（认不出的保留原始 id，不做臆测）
qk_vendor_label() {
  case "$1" in
    0x8086) printf "Intel" ;;
    0x1002) printf "AMD" ;;
    0x10de) printf "NVIDIA" ;;
    0x13b5) printf "ARM" ;;
    0x5143) printf "Qualcomm" ;;
    0x1d87) printf "Rockchip" ;;
    0x14e4) printf "Broadcom" ;;
    0x1010) printf "Imagination" ;;
  esac
}

# 内核驱动名 -> 厂商（ARM 等平台设备没有 PCI vendor 文件，只能靠驱动认）
qk_driver_vendor() {
  case "$1" in
    panfrost|panthor|kbase|mali|mali_kbase|bifrost|midgard|lima) printf "ARM" ;;
    kgsl|msm|adreno) printf "Qualcomm" ;;
    etnaviv|galcore|vivante) printf "Vivante" ;;
    tegra|nvgpu|host1x) printf "NVIDIA" ;;
    rockchip|vop) printf "Rockchip" ;;
    i915|xe) printf "Intel" ;;
    amdgpu|radeon) printf "AMD" ;;
  esac
}

# GPU 利用率（0-100），依次尝试各驱动的 sysfs 导出；全部失败返回 1
# $1 = <drm card>/device；$2 = <drm card>（Intel 的频率文件挂在 card 目录下）
qk_util() {
  qk_dev=$1
  qk_card=$2
  qk_n=$(qk_read "$qk_dev/gpu_busy_percent") && { printf "%s" "$qk_n"; return 0; }
  qk_n=$(qk_read /sys/class/kgsl/kgsl-3d0/gpu_busy_percentage)
  if [ -n "$qk_n" ]; then printf "%s" "$qk_n"; return 0; fi
  qk_n=$(qk_read /sys/class/kgsl/kgsl-3d0/gpubusy)
  if [ -n "$qk_n" ]; then
    set -- $qk_n
    if [ -n "$1" ] && [ "$2" -gt 0 ] 2>/dev/null; then
      printf "%s" "$(( $1 * 100 / $2 ))"
      return 0
    fi
  fi
  qk_n=$(qk_read /sys/class/misc/mali0/device/utilisation)
  if [ -n "$qk_n" ]; then printf "%s" "$qk_n"; return 0; fi
  for qk_d in /sys/class/devfreq/*gpu*; do
    qk_n=$(qk_read "$qk_d/load")
    if [ -n "$qk_n" ]; then printf "%s" "${qk_n%%@*}"; return 0; fi
  done
  # Intel i915/xe 没有 busy 计数器，用当前频率占最高频率的比例近似
  qk_act=$(qk_read "$qk_card/gt_act_freq_mhz" "$qk_dev/gt_act_freq_mhz" "$qk_dev/tile0/gt0/freq0/act_freq")
  qk_max=$(qk_read "$qk_card/gt_max_freq_mhz" "$qk_dev/gt_max_freq_mhz" "$qk_dev/tile0/gt0/freq0/rp0_freq")
  if [ -n "$qk_act" ] && [ "$qk_max" -gt 0 ] 2>/dev/null; then
    printf "%s" "$(( qk_act * 100 / qk_max ))"
    return 0
  fi
  return 1
}

# 显存/共享内存占用，输出 "<used_mb> <total_mb>"；无来源返回 1
qk_mem() {
  qk_dev=$1
  if [ "$2" = "1" ]; then
    qk_used=$(qk_read "$qk_dev/mem_info_gtt_used")
    qk_total=$(qk_read "$qk_dev/mem_info_gtt_total")
  else
    qk_used=$(qk_read "$qk_dev/mem_info_vram_used")
    qk_total=$(qk_read "$qk_dev/mem_info_vis_vram_total" "$qk_dev/mem_info_vram_total")
  fi
  if [ -n "$qk_used" ] && [ "$qk_total" -gt 0 ] 2>/dev/null; then
    printf "%s %s" "$(( qk_used / 1048576 ))" "$(( qk_total / 1048576 ))"
    return 0
  fi
  if [ -n "$qk_used" ]; then
    printf "%s 0" "$(( qk_used / 1048576 ))"
    return 0
  fi
  return 1
}

# GPU 温度（摄氏度），优先 hwmon，其次 thermal_zone 里名字带 gpu 的区域
qk_temp() {
  qk_dev=$1
  for qk_h in "$qk_dev"/hwmon/hwmon*; do
    qk_t=$(qk_read "$qk_h/temp1_input")
    if [ -n "$qk_t" ] && [ "$qk_t" -gt 0 ] 2>/dev/null; then
      printf "%s" "$(( qk_t / 1000 ))"
      return 0
    fi
  done
  for qk_z in /sys/class/thermal/thermal_zone*; do
    qk_ty=$(qk_read "$qk_z/type")
    case "$qk_ty" in
      *gpu*|*GPU*|*mali*|*kgsl*|*adreno*)
        qk_t=$(qk_read "$qk_z/temp")
        if [ -n "$qk_t" ] && [ "$qk_t" -gt 0 ] 2>/dev/null; then
          printf "%s" "$(( qk_t / 1000 ))"
          return 0
        fi
        ;;
    esac
  done
  return 1
}

# ── NVIDIA（nvidia-smi；Jetson/Orin 上的 Tegra GPU 也走这条）─────────────
gpu_available=0
nvidia_integrated=0
cuda_version=""
gpu_csv=""
process_csv=""

if command -v nvidia-smi >/dev/null 2>&1; then
  # Jetson / Orin：GPU 与 CPU 共享内存，属于核显
  if [ -e /etc/nv_tegra_release ] || [ -d /sys/devices/gpu.0 ]; then
    nvidia_integrated=1
  fi

  gpu_query="index,uuid,name,driver_version"
  gpu_query="$gpu_query,temperature.gpu,utilization.gpu,utilization.memory"
  gpu_query="$gpu_query,memory.total,memory.used,memory.free"
  gpu_query="$gpu_query,power.draw,power.limit,fan.speed,pstate"

  cuda_version=$(nvidia-smi 2>/dev/null | sed -n 's/.*CUDA Version: *\([^ |]*\).*/\1/p' | head -n 1)
  gpu_csv=$(nvidia-smi --query-gpu="$gpu_query" --format=csv,noheader,nounits 2>/dev/null)
  if [ -n "$gpu_csv" ]; then
    gpu_available=1
  fi
  process_csv=$(nvidia-smi --query-compute-apps=gpu_uuid,pid,used_gpu_memory,process_name --format=csv,noheader,nounits 2>/dev/null || true)
fi

printf "GPU_AVAILABLE\t%s\n" "$gpu_available"
printf "GPU_NVIDIA_INTEGRATED\t%s\n" "$nvidia_integrated"
printf "GPU_CUDA_VERSION\t%s\n" "$cuda_version"
printf "GPU_ARCH\t%s\n" "${qk_arch:-unknown}"
printf "GPU_INXI\t%s\n" "$qk_inxi"
# inxi 原始输出交给 Rust 解析（shell 里正则拆多行输出太脆）；非 ARM 平台为空
printf "GPU_INXI_BEGIN\n"
if [ -n "$qk_inxi_out" ]; then
  printf "%s\n" "$qk_inxi_out"
fi
printf "GPU_INXI_END\n"
printf "GPU_CSV_BEGIN\n"
if [ -n "$gpu_csv" ]; then
  printf "%s\n" "$gpu_csv"
fi
printf "GPU_CSV_END\n"
printf "GPU_PROCESS_CSV_BEGIN\n"
if [ -n "$process_csv" ]; then
  printf "%s\n" "$process_csv"
fi
printf "GPU_PROCESS_CSV_END\n"

# ── 核显 / 非 NVIDIA 加速卡：纯 sysfs 探测，不依赖任何外部工具 ─────────────
# nvidia-smi 已枚举的 NVIDIA 卡不重复上榜；虚拟机的显示适配器也跳过。
printf "GPU_IGPU_BEGIN\n"

igpu_index=0
if [ -n "$gpu_csv" ]; then
  igpu_index=$(printf "%s\n" "$gpu_csv" | sed -n '$=')
fi
igpu_seen=""

for card in /sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9]; do
  [ -d "$card" ] || continue
  dev="$card/device"
  [ -d "$dev" ] || continue

  dev_path=$(readlink -f "$dev" 2>/dev/null)
  [ -n "$dev_path" ] || dev_path="$dev"
  case " $igpu_seen " in
    *" $dev_path "*) continue ;;
  esac
  igpu_seen="$igpu_seen $dev_path"

  vendor_id=$(qk_read "$dev/vendor")
  driver=$(readlink "$dev/driver" 2>/dev/null)
  driver=${driver##*/}

  if [ "$gpu_available" = "1" ] && [ "$vendor_id" = "0x10de" ]; then
    continue
  fi
  case "$vendor_id" in
    0x1234|0x1b36|0x1af4|0x15ad|0x1013) continue ;;
  esac

  vendor=$(qk_vendor_label "$vendor_id")
  [ -n "$vendor" ] || vendor=$(qk_driver_vendor "$driver")
  [ -n "$vendor" ] || vendor="$vendor_id"
  [ -n "$vendor" ] || vendor="Unknown"

  # 核显判定：Intel/ARM/高通/瑞芯微/博通/Imagination 直接算核显；
  # AMD 看是否有独立显存颗粒（APU 的 mem_info_vram_vendor 为空）；
  # 没有 PCI vendor 文件的都是 SoC 平台设备，一律算核显。
  integrated=0
  case "$vendor_id" in
    0x8086|0x13b5|0x5143|0x1d87|0x14e4|0x1010) integrated=1 ;;
    0x1002)
      vram_vendor=$(qk_read "$dev/mem_info_vram_vendor")
      case "$vram_vendor" in
        ""|system|System) integrated=1 ;;
      esac
      ;;
    "")
      integrated=1
      ;;
  esac

  slot=${dev_path##*/}
  # name_src 标明型号来源：of/id/generic 是「凑出来的」，ARM 上若有 inxi
  # 就换成 inxi 报出的厂商型号（Mali-G52 之类），lspci 认出来的不动。
  name=""
  name_src=""
  if command -v lspci >/dev/null 2>&1; then
    name=$(lspci -s "$slot" 2>/dev/null | head -n 1 | sed -e 's/^[0-9a-fA-F:.]* //' -e 's/^[^:]*: //' -e 's/ (rev .*)$//')
    [ -n "$name" ] && name_src="lspci"
  fi
  if [ -z "$name" ]; then
    compatible=$(tr '\0' '\n' < "$dev/of_node/compatible" 2>/dev/null | head -n 1)
    case "$compatible" in
      *,*) name=${compatible#*,} ;;
      *) name="$compatible" ;;
    esac
    [ -n "$name" ] && name_src="of"
  fi
  if [ -z "$name" ]; then
    if [ -n "$vendor_id" ]; then
      name="$vendor $vendor_id"
      name_src="id"
    else
      name="$vendor GPU"
      name_src="generic"
    fi
  fi
  name=$(printf "%s" "$name" | tr '\t' ' ')

  util=""
  util=$(qk_util "$dev" "$card") || util=""
  set -- $(qk_mem "$dev" "$integrated")
  mem_used=$1
  mem_total=$2
  temp=""
  temp=$(qk_temp "$dev") || temp=""

  set -- "$igpu_index" "igpu-$slot" "$name" "$vendor" "$integrated" "$util" "$mem_used" "$mem_total" "$temp" "$name_src"
  printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "$10"
  igpu_index=$(( igpu_index + 1 ))
done

printf "GPU_IGPU_END\n"
QUICKTERM_GPU_SCRIPT
"#;

enum GpuParseSection {
    None,
    Gpus,
    Processes,
    Integrated,
    /// inxi -G 原始输出（仅 ARM 平台、且远端装了 inxi 时才非空）
    Inxi,
}

pub fn parse_gpu_overview_output(output: &str) -> RemoteGpuOverview {
    let mut overview = RemoteGpuOverview::default();
    let mut section = GpuParseSection::None;
    let mut process_rows = Vec::new();
    let mut nvidia_integrated = false;
    let mut nvidia_gpu_count = 0usize;
    let mut inxi_rows: Vec<String> = Vec::new();
    // 型号是设备树/兜底串凑出来的核显卡下标（等 inxi 解析完再回填）
    let mut integrated_needing_model: Vec<usize> = Vec::new();

    for line in output.lines() {
        match line {
            "GPU_CSV_BEGIN" => {
                section = GpuParseSection::Gpus;
                continue;
            }
            "GPU_CSV_END" => {
                section = GpuParseSection::None;
                continue;
            }
            "GPU_PROCESS_CSV_BEGIN" => {
                section = GpuParseSection::Processes;
                continue;
            }
            "GPU_PROCESS_CSV_END" => {
                section = GpuParseSection::None;
                continue;
            }
            "GPU_IGPU_BEGIN" => {
                section = GpuParseSection::Integrated;
                continue;
            }
            "GPU_IGPU_END" => {
                section = GpuParseSection::None;
                continue;
            }
            "GPU_INXI_BEGIN" => {
                section = GpuParseSection::Inxi;
                continue;
            }
            "GPU_INXI_END" => {
                section = GpuParseSection::None;
                continue;
            }
            _ => {}
        }

        let cols: Vec<&str> = line.split('\t').collect();
        if cols.first() == Some(&"GPU_AVAILABLE") && cols.len() >= 2 {
            overview.available = cols[1] == "1";
            continue;
        }
        if cols.first() == Some(&"GPU_NVIDIA_INTEGRATED") && cols.len() >= 2 {
            nvidia_integrated = cols[1] == "1";
            continue;
        }
        if cols.first() == Some(&"GPU_CUDA_VERSION") && cols.len() >= 2 {
            overview.cuda_version = cols[1].trim().to_string();
            continue;
        }
        if cols.first() == Some(&"GPU_ARCH") && cols.len() >= 2 {
            overview.arch = clean_text(cols[1]);
            continue;
        }
        if cols.first() == Some(&"GPU_INXI") && cols.len() >= 2 {
            overview.inxi_available = cols[1] == "1";
            continue;
        }

        match section {
            GpuParseSection::Gpus => {
                if let Some(gpu) = parse_gpu_csv_line(line) {
                    if overview.driver_version.is_empty() {
                        overview.driver_version = gpu.1;
                    }
                    overview.gpus.push(gpu.0);
                    nvidia_gpu_count = overview.gpus.len();
                }
            }
            GpuParseSection::Processes => {
                if !line.trim().is_empty() {
                    process_rows.push(line.to_string());
                }
            }
            GpuParseSection::Integrated => {
                if let Some((gpu, needs_model)) = parse_integrated_gpu_line(line) {
                    if needs_model {
                        integrated_needing_model.push(overview.gpus.len());
                    }
                    overview.gpus.push(gpu);
                }
            }
            GpuParseSection::Inxi => inxi_rows.push(line.to_string()),
            GpuParseSection::None => {}
        }
    }

    // nvidia-smi 枚举出来的卡统一是 NVIDIA 厂商；Jetson/Orin 这类
    // SoC 上的 Tegra GPU 与 CPU 共享内存，标记为核显。
    for gpu in overview.gpus.iter_mut().take(nvidia_gpu_count) {
        gpu.vendor = "NVIDIA".to_string();
        gpu.integrated = nvidia_integrated;
    }

    // ARM SoC 的核显型号来自设备树（rk3588-mali 之类）或兜底串，
    // 远端装了 inxi 就用它报出的型号覆盖（Mali-G52 之类），按顺序一一对应。
    if !inxi_rows.is_empty() && !integrated_needing_model.is_empty() {
        let inxi_names = parse_inxi_gpu_names(&inxi_rows);
        let mut next = 0usize;
        for index in integrated_needing_model {
            if next >= inxi_names.len() {
                break;
            }
            overview.gpus[index].name = inxi_names[next].clone();
            next += 1;
        }
    }

    // 只有核显可报（无 nvidia-smi）时也算采集成功，否则前端整块加速卡区域不渲染。
    if !overview.gpus.is_empty() {
        overview.available = true;
    }

    let gpu_indexes: HashMap<String, u32> = overview
        .gpus
        .iter()
        .map(|gpu| (gpu.uuid.clone(), gpu.index))
        .collect();
    overview.processes = process_rows
        .iter()
        .filter_map(|line| parse_gpu_process_csv_line(line, &gpu_indexes))
        .collect();

    overview
}

fn parse_gpu_csv_line(line: &str) -> Option<(RemoteGpu, String)> {
    let cols = parse_csv_line(line);
    if cols.len() < 14 {
        return None;
    }

    let gpu = RemoteGpu {
        index: parse_u32(&cols[0]).unwrap_or(0),
        uuid: cols[1].trim().to_string(),
        name: cols[2].trim().to_string(),
        vendor: "NVIDIA".to_string(),
        integrated: false,
        temperature_c: parse_optional_f64(&cols[4]),
        utilization_gpu_percent: parse_optional_f64(&cols[5]),
        utilization_memory_percent: parse_optional_f64(&cols[6]),
        memory_total_mb: parse_u64(&cols[7]).unwrap_or(0),
        memory_used_mb: parse_u64(&cols[8]).unwrap_or(0),
        memory_free_mb: parse_u64(&cols[9]).unwrap_or(0),
        power_draw_w: parse_optional_f64(&cols[10]),
        power_limit_w: parse_optional_f64(&cols[11]),
        fan_speed_percent: parse_optional_f64(&cols[12]),
        pstate: clean_text(&cols[13]),
    };

    Some((gpu, clean_text(&cols[3])))
}

/// 解析一条核显/非 NVIDIA 加速卡记录：
/// `index \t uuid \t name \t vendor \t integrated \t util \t used_mb \t total_mb \t temp \t name_src`
/// 返回 (卡, 型号是否只是设备树/兜底串、需要外部数据源补全)。
fn parse_integrated_gpu_line(line: &str) -> Option<(RemoteGpu, bool)> {
    if line.trim().is_empty() {
        return None;
    }
    let cols: Vec<&str> = line.split('\t').collect();
    if cols.len() < 9 {
        return None;
    }

    let name_src = cols.get(9).map(|value| clean_text(value)).unwrap_or_default();
    let needs_model = matches!(name_src.as_str(), "of" | "id" | "generic");

    let gpu = RemoteGpu {
        index: parse_u32(&cols[0]).unwrap_or(0),
        uuid: clean_text(&cols[1]),
        name: clean_text(&cols[2]),
        vendor: clean_text(&cols[3]),
        integrated: clean_text(&cols[4]) == "1",
        temperature_c: parse_optional_f64(&cols[8]),
        utilization_gpu_percent: parse_optional_f64(&cols[5]),
        utilization_memory_percent: None,
        memory_total_mb: parse_u64(&cols[7]).unwrap_or(0),
        memory_used_mb: parse_u64(&cols[6]).unwrap_or(0),
        memory_free_mb: 0,
        power_draw_w: None,
        power_limit_w: None,
        fan_speed_percent: None,
        pstate: String::new(),
    };

    Some((gpu, needs_model))
}

/// 从 `inxi -G -c 0` 输出里挑出 GPU 型号：
/// 优先 OpenGL renderer（真实型号，如 Mali-G52），其次 Device-N 条目
/// （display-subsystem / simple-framebuffer 这类非 GPU 设备跳过）。
fn parse_inxi_gpu_names(rows: &[String]) -> Vec<String> {
    let mut renderers: Vec<String> = Vec::new();
    let mut devices: Vec<String> = Vec::new();

    for row in rows {
        let text = row.trim();
        // "Graphics:" 这类分组标题不是设备行
        if text.is_empty() || text.ends_with(':') {
            continue;
        }
        let (label, value) = match text.find(':') {
            Some(pos) => (&text[..pos], text[pos + 1..].trim()),
            None => continue,
        };

        if label.starts_with("OpenGL") {
            if let Some(name) = inxi_renderer_name(value) {
                renderers.push(name);
            }
        } else if label.starts_with("Device-") {
            if let Some(name) = inxi_device_name(value) {
                devices.push(name);
            }
        }
    }

    renderers.extend(devices);
    renderers
}

/// `OpenGL: renderer: Mali-G52 v: 3.1 Mesa 22.0` → `Mali-G52`；软件渲染丢弃
fn inxi_renderer_name(value: &str) -> Option<String> {
    let value = value.strip_prefix("renderer:")?.trim();
    let name = cut_before(value, " v:");
    let lower = name.to_ascii_lowercase();
    let software = ["llvmpipe", "softpipe", "swrast", "swrast_dri", "offscreen"];
    if name.is_empty() || software.iter().any(|mark| lower.contains(mark)) {
        return None;
    }
    Some(name)
}

/// `Device-2: mali-bifrost driver: panfrost v: kernel` → `mali-bifrost`
fn inxi_device_name(value: &str) -> Option<String> {
    let name = cut_before(&cut_before(value, " driver:"), " v:");
    let lower = name.to_ascii_lowercase();
    let non_gpu = ["display-subsystem", "simple-framebuffer", "framebuffer", "drm"];
    if name.is_empty() || non_gpu.iter().any(|mark| lower.contains(mark)) {
        return None;
    }
    Some(name)
}

/// 截到标记词之前（标记词不存在时原样返回）
fn cut_before(value: &str, marker: &str) -> String {
    match value.find(marker) {
        Some(pos) => value[..pos].trim().to_string(),
        None => value.trim().to_string(),
    }
}

fn parse_gpu_process_csv_line(
    line: &str,
    gpu_indexes: &HashMap<String, u32>,
) -> Option<RemoteGpuProcess> {
    let cols = parse_csv_line(line);
    if cols.len() < 4 {
        return None;
    }

    let gpu_uuid = clean_text(&cols[0]);
    if gpu_uuid.is_empty() || is_missing(&gpu_uuid) {
        return None;
    }

    Some(RemoteGpuProcess {
        gpu_index: gpu_indexes.get(&gpu_uuid).copied(),
        gpu_uuid,
        pid: parse_u32(&cols[1]).unwrap_or(0),
        used_memory_mb: parse_u64(&cols[2]).unwrap_or(0),
        process_name: cols[3..].join(",").trim().to_string(),
    })
}

fn parse_csv_line(line: &str) -> Vec<String> {
    let chars: Vec<char> = line.chars().collect();
    let mut values = Vec::new();
    let mut current = String::new();
    let mut in_quotes = false;
    let mut index = 0;

    while index < chars.len() {
        let ch = chars[index];
        match ch {
            '"' if in_quotes && chars.get(index + 1) == Some(&'"') => {
                current.push('"');
                index += 1;
            }
            '"' => {
                in_quotes = !in_quotes;
            }
            ',' if !in_quotes => {
                values.push(current.trim().to_string());
                current.clear();
            }
            _ => current.push(ch),
        }
        index += 1;
    }

    values.push(current.trim().to_string());
    values
}

fn clean_text(value: &str) -> String {
    value.trim().to_string()
}

fn is_missing(value: &str) -> bool {
    let normalized = value.trim().to_ascii_lowercase();
    matches!(
        normalized.as_str(),
        "" | "n/a" | "na" | "[n/a]" | "[not supported]" | "not supported"
    )
}

fn parse_optional_f64(value: &str) -> Option<f64> {
    if is_missing(value) {
        return None;
    }
    numeric_prefix(value).and_then(|value| value.parse().ok())
}

fn parse_u64(value: &str) -> Option<u64> {
    if is_missing(value) {
        return None;
    }
    numeric_prefix(value).and_then(|value| value.parse::<f64>().ok().map(|number| number as u64))
}

fn parse_u32(value: &str) -> Option<u32> {
    parse_u64(value).and_then(|value| u32::try_from(value).ok())
}

fn numeric_prefix(value: &str) -> Option<&str> {
    let trimmed = value.trim().trim_end_matches('%').trim();
    let end = trimmed
        .char_indices()
        .take_while(|(_, ch)| ch.is_ascii_digit() || *ch == '.' || *ch == '-')
        .map(|(index, ch)| index + ch.len_utf8())
        .last()
        .unwrap_or(0);

    (end > 0).then_some(&trimmed[..end])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_unavailable_gpu_output() {
        let overview = parse_gpu_overview_output("GPU_AVAILABLE\t0\n");

        assert!(!overview.available);
        assert!(overview.gpus.is_empty());
        assert!(overview.processes.is_empty());
    }

    #[test]
    fn parses_single_gpu_with_metrics() {
        let raw = concat!(
            "GPU_AVAILABLE\t1\n",
            "GPU_CUDA_VERSION\t12.4\n",
            "GPU_CSV_BEGIN\n",
            "0, GPU-abc, NVIDIA RTX 4090, 550.54.14, 43, 77, 31, 24564, 12345, 12219, 180.5, 450.0, 46, P2\n",
            "GPU_CSV_END\n",
            "GPU_PROCESS_CSV_BEGIN\n",
            "GPU_PROCESS_CSV_END\n",
        );

        let overview = parse_gpu_overview_output(raw);

        assert!(overview.available);
        assert_eq!(overview.driver_version, "550.54.14");
        assert_eq!(overview.cuda_version, "12.4");
        assert_eq!(overview.gpus[0].name, "NVIDIA RTX 4090");
        assert_eq!(overview.gpus[0].utilization_gpu_percent, Some(77.0));
        assert_eq!(overview.gpus[0].memory_used_mb, 12345);
        assert_eq!(overview.gpus[0].power_draw_w, Some(180.5));
    }

    #[test]
    fn parses_multiple_gpus_and_missing_optional_metrics() {
        let raw = concat!(
            "GPU_AVAILABLE\t1\n",
            "GPU_CUDA_VERSION\t12.2\n",
            "GPU_CSV_BEGIN\n",
            "0, GPU-a, NVIDIA A100, 535.1, N/A, 0, 0, 40536, 0, 40536, [Not Supported], 400, N/A, P0\n",
            "1, GPU-b, NVIDIA T4, 535.1, 55, 99, 80, 15360, 15000, 360, 67.2, 70.0, [Not Supported], P0\n",
            "GPU_CSV_END\n",
            "GPU_PROCESS_CSV_BEGIN\n",
            "GPU_PROCESS_CSV_END\n",
        );

        let overview = parse_gpu_overview_output(raw);

        assert_eq!(overview.gpus.len(), 2);
        assert_eq!(overview.gpus[0].temperature_c, None);
        assert_eq!(overview.gpus[0].power_draw_w, None);
        assert_eq!(overview.gpus[0].fan_speed_percent, None);
        assert_eq!(overview.gpus[1].fan_speed_percent, None);
    }

    #[test]
    fn maps_gpu_processes_to_indexes() {
        let raw = concat!(
            "GPU_AVAILABLE\t1\n",
            "GPU_CUDA_VERSION\t12.2\n",
            "GPU_CSV_BEGIN\n",
            "0, GPU-a, NVIDIA A100, 535.1, 40, 30, 20, 40536, 1000, 39536, 80, 400, 20, P0\n",
            "1, GPU-b, NVIDIA T4, 535.1, 44, 10, 9, 15360, 512, 14848, 35, 70, 30, P8\n",
            "GPU_CSV_END\n",
            "GPU_PROCESS_CSV_BEGIN\n",
            "GPU-b, 4242, 2048, python\n",
            "GPU_PROCESS_CSV_END\n",
        );

        let overview = parse_gpu_overview_output(raw);

        assert_eq!(overview.processes.len(), 1);
        assert_eq!(overview.processes[0].gpu_index, Some(1));
        assert_eq!(overview.processes[0].pid, 4242);
        assert_eq!(overview.processes[0].used_memory_mb, 2048);
    }

    #[test]
    fn keeps_commas_inside_quoted_process_names() {
        let raw = concat!(
            "GPU_AVAILABLE\t1\n",
            "GPU_CUDA_VERSION\t12.2\n",
            "GPU_CSV_BEGIN\n",
            "0, GPU-a, NVIDIA A100, 535.1, 40, 30, 20, 40536, 1000, 39536, 80, 400, 20, P0\n",
            "GPU_CSV_END\n",
            "GPU_PROCESS_CSV_BEGIN\n",
            "GPU-a, 100, 512, \"python, worker\"\n",
            "GPU_PROCESS_CSV_END\n",
        );

        let overview = parse_gpu_overview_output(raw);

        assert_eq!(overview.processes[0].process_name, "python, worker");
    }

    #[test]
    fn parses_integrated_gpu_rows() {
        let raw = concat!(
            "GPU_AVAILABLE\t0\n",
            "GPU_NVIDIA_INTEGRATED\t0\n",
            "GPU_CUDA_VERSION\t\n",
            "GPU_CSV_BEGIN\n",
            "GPU_CSV_END\n",
            "GPU_PROCESS_CSV_BEGIN\n",
            "GPU_PROCESS_CSV_END\n",
            "GPU_IGPU_BEGIN\n",
            "0\tigpu-fb000000.gpu\trk3588-mali\tARM\t1\t37\t\t\t52\n",
            "1\tigpu-0000:00:02.0\tIntel Corporation UHD Graphics\tIntel\t1\t12\t\t\t\n",
            "GPU_IGPU_END\n",
        );

        let overview = parse_gpu_overview_output(raw);

        // 没有 nvidia-smi 但识别到核显时，采集仍算成功
        assert!(overview.available);
        assert_eq!(overview.gpus.len(), 2);

        assert_eq!(overview.gpus[0].uuid, "igpu-fb000000.gpu");
        assert_eq!(overview.gpus[0].name, "rk3588-mali");
        assert_eq!(overview.gpus[0].vendor, "ARM");
        assert!(overview.gpus[0].integrated);
        assert_eq!(overview.gpus[0].utilization_gpu_percent, Some(37.0));
        assert_eq!(overview.gpus[0].temperature_c, Some(52.0));

        assert_eq!(overview.gpus[1].vendor, "Intel");
        assert!(overview.gpus[1].integrated);
        assert_eq!(overview.gpus[1].utilization_gpu_percent, Some(12.0));
        assert_eq!(overview.gpus[1].temperature_c, None);
        // 核显没有独立显存计数时留 0，前端不渲染显存条
        assert_eq!(overview.gpus[1].memory_total_mb, 0);
    }

    #[test]
    fn marks_jetson_gpu_as_integrated() {
        let raw = concat!(
            "GPU_AVAILABLE\t1\n",
            "GPU_NVIDIA_INTEGRATED\t1\n",
            "GPU_CUDA_VERSION\t11.4\n",
            "GPU_CSV_BEGIN\n",
            "0, GPU-tegra, NVIDIA Tegra X1, 32.1, 40, 5, 3, 3956, 120, 3836, 5.2, 15, N/A, N/A\n",
            "GPU_CSV_END\n",
            "GPU_PROCESS_CSV_BEGIN\n",
            "GPU_PROCESS_CSV_END\n",
            "GPU_IGPU_BEGIN\n",
            "GPU_IGPU_END\n",
        );

        let overview = parse_gpu_overview_output(raw);

        assert_eq!(overview.gpus.len(), 1);
        assert_eq!(overview.gpus[0].vendor, "NVIDIA");
        assert!(overview.gpus[0].integrated);
    }

    #[test]
    fn prefers_inxi_model_for_platform_gpu() {
        let raw = concat!(
            "GPU_AVAILABLE\t0\n",
            "GPU_NVIDIA_INTEGRATED\t0\n",
            "GPU_CUDA_VERSION\t\n",
            "GPU_ARCH\taarch64\n",
            "GPU_INXI\t1\n",
            "GPU_INXI_BEGIN\n",
            "Graphics:\n",
            "  Device-1: display-subsystem driver: rockchip_drm v: N/A\n",
            "  Device-2: mali-bifrost driver: panfrost v: kernel\n",
            "  OpenGL: renderer: Mali-G52 v: 3.1 Mesa 22.0\n",
            "GPU_INXI_END\n",
            "GPU_CSV_BEGIN\n",
            "GPU_CSV_END\n",
            "GPU_PROCESS_CSV_BEGIN\n",
            "GPU_PROCESS_CSV_END\n",
            "GPU_IGPU_BEGIN\n",
            "0\tigpu-fb000000.gpu\trk3588-mali\tARM\t1\t37\t\t\t52\tof\n",
            "1\tigpu-0000:00:02.0\tIntel Corporation UHD Graphics\tIntel\t1\t12\t\t\t\tlspci\n",
            "GPU_IGPU_END\n",
        );

        let overview = parse_gpu_overview_output(raw);

        assert_eq!(overview.arch, "aarch64");
        assert!(overview.inxi_available);
        // 设备树名字换成 inxi 报出的型号
        assert_eq!(overview.gpus[0].name, "Mali-G52");
        // lspci 已经给出完整型号的卡不动
        assert_eq!(overview.gpus[1].name, "Intel Corporation UHD Graphics");
    }

    #[test]
    fn keeps_device_tree_name_without_inxi() {
        let raw = concat!(
            "GPU_AVAILABLE\t0\n",
            "GPU_NVIDIA_INTEGRATED\t0\n",
            "GPU_CUDA_VERSION\t\n",
            "GPU_ARCH\taarch64\n",
            "GPU_INXI\t0\n",
            "GPU_INXI_BEGIN\n",
            "GPU_INXI_END\n",
            "GPU_CSV_BEGIN\n",
            "GPU_CSV_END\n",
            "GPU_PROCESS_CSV_BEGIN\n",
            "GPU_PROCESS_CSV_END\n",
            "GPU_IGPU_BEGIN\n",
            "0\tigpu-fb000000.gpu\trk3588-mali\tARM\t1\t37\t\t\t52\tof\n",
            "GPU_IGPU_END\n",
        );

        let overview = parse_gpu_overview_output(raw);

        assert_eq!(overview.arch, "aarch64");
        assert!(!overview.inxi_available);
        assert_eq!(overview.gpus[0].name, "rk3588-mali");
    }

    #[test]
    fn extracts_inxi_names_and_skips_software_renderers() {
        let rows = vec![
            "Graphics:".to_string(),
            "  Device-1: display-subsystem driver: rockchip_drm v: N/A".to_string(),
            "  OpenGL: renderer: llvmpipe (LLVM 15.0) v: 4.5".to_string(),
            "  OpenGL: renderer: Mali-G610 v: 3.1 Mesa 23.0".to_string(),
        ];

        assert_eq!(parse_inxi_gpu_names(&rows), vec!["Mali-G610".to_string()]);
    }
}
