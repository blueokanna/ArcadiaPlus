enum DashboardService {
  disneyPlus('Disney+', 'https://www.disneyplus.com/'),
  google('Google', 'https://www.google.com/generate_204'),
  github('GitHub', 'https://github.com/'),
  gemini('Gemini', 'https://gemini.google.com/app'),
  claude('Claude', 'https://claude.ai/'),
  muse('Muse AI', 'https://muse.ai/'),
  youtube('YouTube', 'https://www.youtube.com/generate_204'),
  chatgpt('ChatGPT', 'https://chatgpt.com/'),
  netflix('Netflix', 'https://www.netflix.com/robots.txt'),
  primeVideo('Prime Video', 'https://www.primevideo.com/robots.txt'),
  appleTv('Apple TV', 'https://tv.apple.com/robots.txt'),
  spotify('Spotify', 'https://www.spotify.com/robots.txt'),
  twitch('Twitch', 'https://www.twitch.tv/robots.txt'),
  steam('Steam', 'https://store.steampowered.com/robots.txt'),
  bilibili('bilibili', 'https://www.bilibili.com/robots.txt'),
  tiktok('TikTok', 'https://www.tiktok.com/robots.txt'),
  telegram('Telegram', 'https://telegram.org/robots.txt'),
  discord('Discord', 'https://discord.com/robots.txt'),
  whatsapp('WhatsApp', 'https://www.whatsapp.com/robots.txt'),
  instagram('Instagram', 'https://www.instagram.com/robots.txt'),
  x('X', 'https://x.com/robots.txt'),
  reddit('Reddit', 'https://www.reddit.com/robots.txt'),
  signal('Signal', 'https://signal.org/robots.txt'),
  bluesky('Bluesky', 'https://bsky.app/robots.txt'),
  wikipedia('Wikipedia', 'https://www.wikipedia.org/robots.txt'),
  cloudflare('Cloudflare', 'https://www.cloudflare.com/robots.txt'),
  gitlab('GitLab', 'https://gitlab.com/robots.txt'),
  stackOverflow('Stack Overflow', 'https://stackoverflow.com/robots.txt'),
  huggingFace('Hugging Face', 'https://huggingface.co/robots.txt'),
  baidu('Baidu', 'https://www.baidu.com/robots.txt'),
  duckDuckGo('DuckDuckGo', 'https://duckduckgo.com/robots.txt'),
  notion('Notion', 'https://www.notion.com/robots.txt');

  const DashboardService(this.label, this.url);

  final String label;
  final String url;
}

enum DashboardServiceGroup {
  essentials([
    DashboardService.disneyPlus,
    DashboardService.google,
    DashboardService.github,
    DashboardService.gemini,
    DashboardService.claude,
    DashboardService.muse,
    DashboardService.youtube,
    DashboardService.chatgpt,
  ]),
  media([
    DashboardService.netflix,
    DashboardService.primeVideo,
    DashboardService.appleTv,
    DashboardService.spotify,
    DashboardService.twitch,
    DashboardService.steam,
    DashboardService.bilibili,
    DashboardService.tiktok,
  ]),
  social([
    DashboardService.telegram,
    DashboardService.discord,
    DashboardService.whatsapp,
    DashboardService.instagram,
    DashboardService.x,
    DashboardService.reddit,
    DashboardService.signal,
    DashboardService.bluesky,
  ]),
  web([
    DashboardService.wikipedia,
    DashboardService.cloudflare,
    DashboardService.gitlab,
    DashboardService.stackOverflow,
    DashboardService.huggingFace,
    DashboardService.baidu,
    DashboardService.duckDuckGo,
    DashboardService.notion,
  ]);

  const DashboardServiceGroup(this.services);

  final List<DashboardService> services;
}
