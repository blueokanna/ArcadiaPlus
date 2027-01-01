use nextjson::{FormatDecoder, NsonDeserialize, NsonSerialize, Value};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, NsonSerialize, NsonDeserialize)]
#[nextjson(rename_all = "snake_case")]
pub enum Preference {
    #[default]
    System,
    Light,
    Dark,
}

impl Preference {
    pub const ALL: [Self; 3] = [Self::System, Self::Light, Self::Dark];

    pub fn label(self, language: crate::model::Language) -> &'static str {
        match self {
            Self::System => language.get("System", "跟随系统"),
            Self::Light => language.get("Light", "浅色"),
            Self::Dark => language.get("Dark", "深色"),
        }
    }

    pub fn is_dark(self, system_dark: bool) -> bool {
        match self {
            Self::System => system_dark,
            Self::Light => false,
            Self::Dark => true,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, NsonSerialize, NsonDeserialize)]
#[nextjson(rename_all = "snake_case")]
pub enum NavigationMaterial {
    #[default]
    Material,
    LiquidGlass,
    AeroGlass,
    GaussianBlur,
    Solid,
}

impl NavigationMaterial {
    pub const ALL: [Self; 5] = [
        Self::Material,
        Self::LiquidGlass,
        Self::AeroGlass,
        Self::GaussianBlur,
        Self::Solid,
    ];

    pub fn label(self, lang: crate::model::Language) -> &'static str {
        match self {
            Self::Material => lang.get("Material 3", "Material 3"),
            Self::LiquidGlass => lang.get("Liquid glass", "液态玻璃"),
            Self::AeroGlass => lang.get("Aero glass", "Aero 玻璃"),
            Self::GaussianBlur => lang.get("Gaussian blur", "高斯模糊"),
            Self::Solid => lang.get("Solid", "纯色"),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, NsonSerialize, NsonDeserialize)]
#[nextjson(rename_all = "snake_case")]
pub enum DashboardSection {
    QuickActions,
    Services,
    Traffic,
    ExitIp,
    SpeedTest,
}

impl DashboardSection {
    pub const ALL: [Self; 5] = [
        Self::QuickActions,
        Self::Services,
        Self::Traffic,
        Self::ExitIp,
        Self::SpeedTest,
    ];

    pub const fn card_id(self) -> &'static str {
        match self {
            Self::QuickActions => "quick",
            Self::Services => "services",
            Self::Traffic => "chart",
            Self::ExitIp => "exit",
            Self::SpeedTest => "speed",
        }
    }

    pub fn label(self, lang: crate::model::Language) -> &'static str {
        match self {
            Self::QuickActions => lang.get("Quick Actions", "快捷操作"),
            Self::Services => lang.get("Service Status", "服务状态"),
            Self::Traffic => lang.get("Traffic Statistics", "流量统计"),
            Self::ExitIp => lang.get("Exit IP assessment", "出口 IP 评估"),
            Self::SpeedTest => lang.get("Network speed test", "网络测速"),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, NsonSerialize, NsonDeserialize)]
#[nextjson(rename_all = "snake_case")]
pub enum RendererPreference {
    #[default]
    Automatic,
    Vulkan,
    OpenGl,
}

#[cfg(feature = "desktop")]
impl RendererPreference {
    #[cfg(feature = "experimental-opengl")]
    pub const ALL: [Self; 3] = [Self::Automatic, Self::Vulkan, Self::OpenGl];

    #[cfg(feature = "experimental-opengl")]
    pub fn label(self, language: crate::model::Language) -> &'static str {
        match self {
            Self::Automatic => language.get("Automatic", "自动"),
            Self::Vulkan => "Vulkan",
            Self::OpenGl => "OpenGL",
        }
    }

    pub fn startup_override() -> Option<Self> {
        match std::env::var("ARCADIA_RENDERER").as_deref() {
            Ok("auto") => Some(Self::Automatic),
            Ok("vulkan") => Some(Self::Vulkan),
            #[cfg(feature = "experimental-opengl")]
            Ok("opengl") => Some(Self::OpenGl),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq, NsonSerialize, NsonDeserialize)]
#[nextjson(default)]
pub struct LayoutPreferences {
    #[nextjson(deserialize_with = "read_choice")]
    pub navigation: NavigationMaterial,
    pub bottom_navigation: bool,
    #[nextjson(deserialize_with = "read_sections")]
    pub hidden: Vec<DashboardSection>,
    pub compact: bool,
    #[nextjson(deserialize_with = "read_choice")]
    pub renderer: RendererPreference,
}

fn read_choice<'de, D, T>(decoder: &mut D) -> Result<T, D::Error>
where
    D: FormatDecoder<'de>,
    T: for<'value> NsonDeserialize<'value>,
{
    nextjson::from_value(tagged_choice(Value::nextdecode(decoder)?)).map_err(Into::into)
}

fn read_sections<'de, D: FormatDecoder<'de>>(
    decoder: &mut D,
) -> Result<Vec<DashboardSection>, D::Error> {
    Vec::<Value>::nextdecode(decoder)?
        .into_iter()
        .map(|choice| nextjson::from_value(tagged_choice(choice)).map_err(Into::into))
        .collect()
}

fn tagged_choice(choice: Value) -> Value {
    match choice {
        // Earlier releases use plain enum names. Nextjson expects single-key objects.
        Value::String(name) => Value::Object([(name, Value::Null)].into_iter().collect()),
        choice => choice,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Colors {
    pub surface: u32,
    pub container: u32,
    pub high: u32,
    pub text: u32,
    pub muted: u32,
    pub primary: u32,
    pub tertiary: u32,
    pub on_primary: u32,
    pub primary_container: u32,
    pub on_container: u32,
    pub outline: u32,
    pub success: u32,
    pub error: u32,
}

impl Colors {
    pub const fn new(dark: bool) -> Self {
        if dark {
            Self {
                surface: 0x0e1116,
                container: 0x1c1f24,
                high: 0x262a2f,
                text: 0xe2e4ed,
                muted: 0xc1c7d4,
                primary: 0xa4cafa,
                tertiary: 0xffbe98,
                on_primary: 0x003253,
                primary_container: 0x304661,
                on_container: 0xe0ebff,
                outline: 0x414956,
                success: 0x9bdfc7,
                error: 0xffb4ab,
            }
        } else {
            Self {
                surface: 0xebeaf2,
                container: 0xfafafb,
                high: 0xe4e5ee,
                text: 0x191d24,
                muted: 0x3f4753,
                primary: 0x004876,
                tertiary: 0x784009,
                on_primary: 0xffffff,
                primary_container: 0xc2d9fb,
                on_container: 0x132b47,
                outline: 0xc0cad8,
                success: 0x206951,
                error: 0xa32924,
            }
        }
    }

    pub fn traffic_tile(self, download: bool, dark: bool) -> u32 {
        let accent = if download {
            self.primary
        } else {
            self.tertiary
        };
        let strength = if dark { 16 } else { 10 };
        [16, 8, 0].into_iter().fold(0, |rgb, shift| {
            let base = (self.container >> shift) & 255;
            let tint = (accent >> shift) & 255;
            let channel = (base * (100 - strength) + tint * strength + 50) / 100;
            rgb | (channel << shift)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn layout_preferences_accept_preexisting_json() {
        let saved = r#"{"navigation":"aero_glass","hidden":["traffic","exit_ip"]}"#;
        let layout: LayoutPreferences = nextjson::from_str(saved).unwrap();
        assert_eq!(layout.navigation, NavigationMaterial::AeroGlass);
        assert_eq!(
            layout.hidden,
            [DashboardSection::Traffic, DashboardSection::ExitIp]
        );
        assert_eq!(layout.renderer, RendererPreference::Automatic);
        assert!(!layout.compact);
        let updated = nextjson::to_string(&layout).unwrap();
        assert_eq!(
            nextjson::from_str::<LayoutPreferences>(&updated).unwrap(),
            layout
        );
    }
}
