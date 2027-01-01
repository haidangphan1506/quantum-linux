//! Nhiệt độ CPU, GPU, SSD và trạng thái GPU AMD, đọc từ sysfs (hwmon và drm).
//! Các đường dẫn được tìm một lần; mỗi lần lấy mẫu chỉ đọc file, không chạy tiến trình nào.

use serde_json::{json, Map, Value};
use std::fs;
use std::path::{Path, PathBuf};

const CPU_NAMES: [&str; 5] = ["k10temp", "coretemp", "zenpower", "cpu_thermal", "acpitz"];
const CPU_LABELS: [&str; 3] = ["Tctl", "Tdie", "Package id 0"];
const GPU_NAMES: [&str; 5] = ["amdgpu", "nouveau", "radeon", "i915", "xe"];
const GPU_LABELS: [&str; 2] = ["edge", "junction"];
const SSD_NAMES: [&str; 2] = ["nvme", "drivetemp"];
const SSD_LABELS: [&str; 1] = ["Composite"];
/// Dự phòng khi không có sensor CPU nào được nhận ra.
const THERMAL_ZONE0: &str = "/sys/class/thermal/thermal_zone0/temp";

/// Một file temp*_input của hwmon, kèm tên chip và nhãn.
struct Temp {
    name: String,
    label: String,
    path: PathBuf,
}

/// Thư mục device của một card AMD có gpu_busy_percent.
pub struct Sensors {
    cpu: Option<PathBuf>,
    gpu_temp: Option<PathBuf>,
    ssd: Option<PathBuf>,
    card: Option<PathBuf>,
}

/// Nội dung file, không có khoảng trắng đầu cuối; chuỗi rỗng nếu không đọc được.
fn text(path: &Path) -> String {
    fs::read_to_string(path).map(|s| s.trim().to_string()).unwrap_or_default()
}

/// Các mục trong thư mục, theo thứ tự tên (giống glob của shell).
fn sorted_entries(dir: &Path, prefix: &str) -> Vec<PathBuf> {
    let Ok(read) = fs::read_dir(dir) else { return vec![] };
    let mut out: Vec<PathBuf> = read
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.file_name().is_some_and(|n| n.to_string_lossy().starts_with(prefix)))
        .collect();
    out.sort();
    out
}

/// Mọi temp*_input của mọi hwmon, theo thứ tự tên.
fn temps(base: &Path) -> Vec<Temp> {
    let mut out = Vec::new();
    for hwmon in sorted_entries(&base.join("class/hwmon"), "hwmon") {
        let name = text(&hwmon.join("name"));
        for input in sorted_entries(&hwmon, "temp") {
            let Some(file) = input.file_name().map(|n| n.to_string_lossy().into_owned()) else { continue };
            let Some(stem) = file.strip_suffix("_input") else { continue };
            let label = text(&hwmon.join(format!("{stem}_label")));
            out.push(Temp { name: name.clone(), label, path: input });
        }
    }
    out
}

/// Như pick_sensor của shell: theo thứ tự tên chip, ưu tiên nhãn; nếu không có nhãn nào khớp thì lấy
/// sensor đầu tiên của chip đó.
fn pick(temps: &[Temp], names: &[&str], labels: &[&str]) -> Option<PathBuf> {
    for name in names {
        let chip: Vec<&Temp> = temps.iter().filter(|t| t.name == *name).collect();
        for label in labels {
            if let Some(hit) = chip.iter().find(|t| t.label == *label) {
                return Some(hit.path.clone());
            }
        }
        if let Some(first) = chip.first() {
            return Some(first.path.clone());
        }
    }
    None
}

/// Card đầu tiên (theo tên) có gpu_busy_percent; thư mục device của nó.
fn find_card(base: &Path) -> Option<PathBuf> {
    sorted_entries(&base.join("class/drm"), "card")
        .into_iter()
        .map(|c| c.join("device"))
        .find(|d| d.join("gpu_busy_percent").is_file())
}

/// Đọc «0: 500Mhz» và «1: 2000Mhz *»: trả về (MHz hiện tại, MHz lớn nhất).
pub fn parse_sclk(text: &str) -> (i64, i64) {
    let (mut cur, mut max) = (0, 0);
    for line in text.lines() {
        let mut fields = line.split_whitespace().skip(1);
        let Some(mhz) = fields.next().and_then(|m| m.trim_end_matches("Mhz").parse::<i64>().ok()) else {
            continue;
        };
        if fields.next() == Some("*") {
            cur = mhz;
        }
        max = max.max(mhz);
    }
    (cur, max)
}

impl Sensors {
    /// Tìm sensor trong `base` (thường là /sys). Máy không có GPU AMD thì card là None.
    pub fn discover(base: &Path) -> Self {
        let temps = temps(base);
        Self {
            cpu: pick(&temps, &CPU_NAMES, &CPU_LABELS),
            gpu_temp: pick(&temps, &GPU_NAMES, &GPU_LABELS),
            ssd: pick(&temps, &SSD_NAMES, &SSD_LABELS),
            card: find_card(base),
        }
    }

    /// Nhiệt độ tính bằng °C; null nếu không có sensor hoặc không đọc được.
    fn celsius(path: Option<&Path>) -> Value {
        path.and_then(|p| text(p).parse::<f64>().ok()).map_or(Value::Null, |v| json!(v / 1000.0))
    }

    /// Các trường thêm vào gói «sysinfo». `cpuTemp` dùng thermal_zone0 khi không có sensor CPU.
    pub fn read(&self) -> Map<String, Value> {
        let cpu = if self.cpu.is_some() {
            Self::celsius(self.cpu.as_deref())
        } else {
            Self::celsius(Some(Path::new(THERMAL_ZONE0)))
        };
        let mut out = Map::new();
        out.insert("cpuTemp".into(), cpu);
        out.insert("gpuTemp".into(), Self::celsius(self.gpu_temp.as_deref()));
        out.insert("ssdTemp".into(), Self::celsius(self.ssd.as_deref()));
        out.insert("gpu".into(), self.gpu());
        out
    }

    /// Trạng thái GPU: busy theo phần trăm, MHz, VRAM (byte), công suất (µW), mức hiệu năng.
    /// null nếu không có card hoặc không đọc được gpu_busy_percent.
    fn gpu(&self) -> Value {
        let Some(dev) = &self.card else { return Value::Null };
        let Ok(busy) = text(&dev.join("gpu_busy_percent")).parse::<i64>() else { return Value::Null };
        let (mhz, max_mhz) = parse_sclk(&text(&dev.join("pp_dpm_sclk")));
        let num = |file: &str| text(&dev.join(file)).parse::<i64>().unwrap_or(0);
        let power = sorted_entries(&dev.join("hwmon"), "hwmon")
            .into_iter()
            .find_map(|h| text(&h.join("power1_average")).parse::<i64>().ok());
        json!({
            "busy": busy,
            "mhz": mhz,
            "maxMhz": max_mhz,
            "vramUsed": num("mem_info_vram_used"),
            "vramTotal": num("mem_info_vram_total"),
            "power": power,
            "perf": text(&dev.join("power_dpm_force_performance_level")),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Cây sysfs giả trong thư mục tạm riêng của mỗi bài test.
    struct Fake(PathBuf);

    impl Fake {
        fn new(name: &str) -> Self {
            let dir = std::env::temp_dir().join(format!("qs-sensors-{}-{name}", std::process::id()));
            let _ = fs::remove_dir_all(&dir);
            fs::create_dir_all(&dir).unwrap();
            Self(dir)
        }

        fn put(&self, rel: &str, content: &str) {
            let path = self.0.join(rel);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, content).unwrap();
        }
    }

    impl Drop for Fake {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn parses_sclk_levels() {
        assert_eq!(parse_sclk("0: 500Mhz\n1: 1200Mhz *\n2: 2400Mhz\n"), (1200, 2400));
        assert_eq!(parse_sclk(""), (0, 0));
        assert_eq!(parse_sclk("0: x\n"), (0, 0));
    }

    #[test]
    fn picks_by_name_then_label() {
        let fake = Fake::new("pick");
        fake.put("class/hwmon/hwmon0/name", "acpitz\n");
        fake.put("class/hwmon/hwmon0/temp1_input", "40000\n");
        fake.put("class/hwmon/hwmon1/name", "k10temp\n");
        fake.put("class/hwmon/hwmon1/temp1_input", "50000\n");
        fake.put("class/hwmon/hwmon1/temp1_label", "Tccd1\n");
        fake.put("class/hwmon/hwmon1/temp2_input", "61000\n");
        fake.put("class/hwmon/hwmon1/temp2_label", "Tctl\n");
        fake.put("class/hwmon/hwmon2/name", "amdgpu\n");
        fake.put("class/hwmon/hwmon2/temp1_input", "45000\n");
        fake.put("class/hwmon/hwmon2/temp1_label", "edge\n");
        fake.put("class/hwmon/hwmon3/name", "nvme\n");
        fake.put("class/hwmon/hwmon3/temp1_input", "33000\n");
        fake.put("class/hwmon/hwmon3/temp1_label", "Composite\n");

        let s = Sensors::discover(&fake.0);
        assert_eq!(s.cpu, Some(fake.0.join("class/hwmon/hwmon1/temp2_input")));
        assert_eq!(s.gpu_temp, Some(fake.0.join("class/hwmon/hwmon2/temp1_input")));
        assert_eq!(s.ssd, Some(fake.0.join("class/hwmon/hwmon3/temp1_input")));
        assert_eq!(s.card, None);

        let r = s.read();
        assert_eq!(r["cpuTemp"], json!(61.0));
        assert_eq!(r["gpuTemp"], json!(45.0));
        assert_eq!(r["ssdTemp"], json!(33.0));
        assert_eq!(r["gpu"], Value::Null);
    }

    #[test]
    fn falls_back_to_first_sensor_of_chip() {
        let fake = Fake::new("fallback");
        fake.put("class/hwmon/hwmon0/name", "coretemp\n");
        fake.put("class/hwmon/hwmon0/temp3_input", "70500\n");
        let s = Sensors::discover(&fake.0);
        assert_eq!(s.cpu, Some(fake.0.join("class/hwmon/hwmon0/temp3_input")));
        assert_eq!(s.read()["cpuTemp"], json!(70.5));
    }

    #[test]
    fn reads_amd_gpu_state() {
        let fake = Fake::new("gpu");
        fake.put("class/drm/card0/device/gpu_busy_percent", "37\n");
        fake.put("class/drm/card0/device/pp_dpm_sclk", "0: 500Mhz\n1: 2100Mhz *\n");
        fake.put("class/drm/card0/device/mem_info_vram_used", "1073741824\n");
        fake.put("class/drm/card0/device/mem_info_vram_total", "8589934592\n");
        fake.put("class/drm/card0/device/power_dpm_force_performance_level", "auto\n");
        fake.put("class/drm/card0/device/hwmon/hwmon4/power1_average", "12500000\n");

        let s = Sensors::discover(&fake.0);
        assert_eq!(s.card, Some(fake.0.join("class/drm/card0/device")));
        let g = &s.read()["gpu"];
        assert_eq!(g["busy"], json!(37));
        assert_eq!(g["mhz"], json!(2100));
        assert_eq!(g["maxMhz"], json!(2100));
        assert_eq!(g["vramUsed"], json!(1073741824));
        assert_eq!(g["vramTotal"], json!(8589934592_i64));
        assert_eq!(g["power"], json!(12500000));
        assert_eq!(g["perf"], json!("auto"));
    }

    #[test]
    fn missing_everything_is_null_not_error() {
        let fake = Fake::new("empty");
        let r = Sensors::discover(&fake.0).read();
        assert_eq!(r["gpu"], Value::Null);
        assert_eq!(r["gpuTemp"], Value::Null);
        assert_eq!(r["ssdTemp"], Value::Null);
    }
}
