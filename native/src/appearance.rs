#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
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

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize)]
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
                surface: 0x101317,
                container: 0x20242b,
                high: 0x262b34,
                text: 0xe3e6ef,
                muted: 0xc1c7d4,
                primary: 0xa4c9fb,
                tertiary: 0xf1bf91,
                on_primary: 0x102c49,
                primary_container: 0x273442,
                on_container: 0xe0ebff,
                outline: 0x414956,
                success: 0x9bdfc7,
                error: 0xffb4ab,
            }
        } else {
            Self {
                surface: 0xe9edf2,
                container: 0xf9fbfe,
                high: 0xe3e9f3,
                text: 0x1a202a,
                muted: 0x4d5968,
                primary: 0x004b78,
                tertiary: 0x804719,
                on_primary: 0xffffff,
                primary_container: 0xd7e7fc,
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
