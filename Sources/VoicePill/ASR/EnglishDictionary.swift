import Foundation

enum AppContextProfile: String, Sendable {
    case general
    case ide
    case messenger
}

struct EnglishReplacementRule: Equatable, Sendable {
    let source: String
    let target: String
    let matchRussianCases: Bool
    let scope: DictionaryProfileScope

    init(
        source: String,
        target: String,
        matchRussianCases: Bool = false,
        scope: DictionaryProfileScope = .all
    ) {
        self.source = source
        self.target = target
        self.matchRussianCases = matchRussianCases
        self.scope = scope
    }
}

enum EnglishDictionary {
    static let builtInRules: [EnglishReplacementRule] = [
        // Multi-word phrases first (longest match wins)
        EnglishReplacementRule(source: "чат джи пи ти", target: "ChatGPT"),
        EnglishReplacementRule(source: "чат джипити", target: "ChatGPT"),
        EnglishReplacementRule(source: "чат гпт", target: "ChatGPT"),
        EnglishReplacementRule(source: "чат жпт", target: "ChatGPT"),
        EnglishReplacementRule(source: "чатгпт", target: "ChatGPT"),
        EnglishReplacementRule(source: "опэн аи", target: "OpenAI"),
        EnglishReplacementRule(source: "опен аи", target: "OpenAI"),
        EnglishReplacementRule(source: "опенаи", target: "OpenAI"),
        EnglishReplacementRule(source: "клод код", target: "Claude Code"),
        EnglishReplacementRule(source: "клауд код", target: "Claude Code"),
        EnglishReplacementRule(source: "ви эс код", target: "VS Code"),
        EnglishReplacementRule(source: "вс код", target: "VS Code"),
        EnglishReplacementRule(source: "виэскод", target: "VS Code"),
        EnglishReplacementRule(source: "гугл хром", target: "Google Chrome"),
        EnglishReplacementRule(source: "свифт юай", target: "SwiftUI"),
        EnglishReplacementRule(source: "свифтюай", target: "SwiftUI"),
        EnglishReplacementRule(source: "пул реквест", target: "pull request"),
        EnglishReplacementRule(source: "пулл реквест", target: "pull request"),
        EnglishReplacementRule(source: "мердж реквест", target: "merge request"),
        EnglishReplacementRule(source: "эйч ти эм эл", target: "HTML"),
        EnglishReplacementRule(source: "эй пи ай", target: "API"),
        EnglishReplacementRule(source: "пи ди эф", target: "PDF"),
        EnglishReplacementRule(source: "си эс эс", target: "CSS"),
        EnglishReplacementRule(source: "эс эс эйч", target: "SSH"),
        EnglishReplacementRule(source: "гит хаб", target: "GitHub"),
        EnglishReplacementRule(source: "гит лаб", target: "GitLab"),
        EnglishReplacementRule(source: "тайп скрипт", target: "TypeScript"),
        EnglishReplacementRule(source: "джава скрипт", target: "JavaScript"),
        EnglishReplacementRule(source: "си плюс плюс", target: "C++"),
        EnglishReplacementRule(source: "си шарп", target: "C#"),
        EnglishReplacementRule(source: "си-шарп", target: "C#"),
        EnglishReplacementRule(source: "эф шарп", target: "F#"),
        EnglishReplacementRule(source: "обджектив си", target: "Objective-C"),
        EnglishReplacementRule(source: "обджектив-си", target: "Objective-C"),
        EnglishReplacementRule(source: "обжектив си", target: "Objective-C"),
        EnglishReplacementRule(source: "пи эйч пи", target: "PHP"),
        EnglishReplacementRule(source: "го ленг", target: "Go"),
        EnglishReplacementRule(source: "го лэнг", target: "Go"),
        EnglishReplacementRule(source: "пауэр шелл", target: "PowerShell"),
        EnglishReplacementRule(source: "павер шелл", target: "PowerShell"),
        EnglishReplacementRule(source: "вижуал бейсик", target: "Visual Basic"),
        EnglishReplacementRule(source: "зед эс эйч", target: "Zsh"),
        EnglishReplacementRule(source: "зи эс эйч", target: "Zsh"),
        EnglishReplacementRule(source: "анти гравити", target: "Antigravity"),
        EnglishReplacementRule(source: "анти-гравити", target: "Antigravity"),
        EnglishReplacementRule(source: "anti-graviti", target: "Antigravity"),
        EnglishReplacementRule(source: "anti graviti", target: "Antigravity"),
        EnglishReplacementRule(source: "anti-gravity", target: "Antigravity"),
        EnglishReplacementRule(source: "antigraviti", target: "Antigravity"),
        EnglishReplacementRule(source: "чат-гпт", target: "ChatGPT"),
        EnglishReplacementRule(source: "chat gpt", target: "ChatGPT"),
        EnglishReplacementRule(source: "мак ос", target: "macOS"),
        EnglishReplacementRule(source: "ай ос", target: "iOS"),
        EnglishReplacementRule(source: "вай фай", target: "Wi-Fi"),
        EnglishReplacementRule(source: "вай-фай", target: "Wi-Fi"),
        EnglishReplacementRule(source: "тик ток", target: "TikTok"),
        EnglishReplacementRule(source: "экс код", target: "Xcode"),
        EnglishReplacementRule(source: "апп стор", target: "App Store", matchRussianCases: true),
        EnglishReplacementRule(source: "ап стор", target: "App Store", matchRussianCases: true),
        EnglishReplacementRule(source: "эпп стор", target: "App Store", matchRussianCases: true),
        EnglishReplacementRule(source: "эп стор", target: "App Store", matchRussianCases: true),
        EnglishReplacementRule(source: "аппстор", target: "App Store", matchRussianCases: true),
        EnglishReplacementRule(source: "апстор", target: "App Store", matchRussianCases: true),
        EnglishReplacementRule(source: "яндекс гоу", target: "Yandex Go"),
        EnglishReplacementRule(source: "яндекс го", target: "Yandex Go"),
        EnglishReplacementRule(source: "яндекс-гоу", target: "Yandex Go"),
        EnglishReplacementRule(source: "яндекс-го", target: "Yandex Go"),
        EnglishReplacementRule(source: "гугл мэпс", target: "Google Maps"),
        EnglishReplacementRule(source: "гугл мепс", target: "Google Maps"),
        EnglishReplacementRule(source: "гугл мапс", target: "Google Maps"),
        EnglishReplacementRule(source: "гугл драйв", target: "Google Drive", matchRussianCases: true),
        EnglishReplacementRule(source: "гугл докс", target: "Google Docs"),
        EnglishReplacementRule(source: "гугл мит", target: "Google Meet"),
        EnglishReplacementRule(source: "эппл пей", target: "Apple Pay"),
        EnglishReplacementRule(source: "эпл пей", target: "Apple Pay"),
        EnglishReplacementRule(source: "эппл пэй", target: "Apple Pay"),
        EnglishReplacementRule(source: "эпл пэй", target: "Apple Pay"),
        EnglishReplacementRule(source: "эппл мьюзик", target: "Apple Music"),
        EnglishReplacementRule(source: "эпл мьюзик", target: "Apple Music"),
        EnglishReplacementRule(source: "эппл вотч", target: "Apple Watch"),
        EnglishReplacementRule(source: "эпл вотч", target: "Apple Watch"),
        EnglishReplacementRule(source: "вижн про", target: "Vision Pro"),
        EnglishReplacementRule(source: "вижен про", target: "Vision Pro"),
        EnglishReplacementRule(source: "ай клауд", target: "iCloud"),
        EnglishReplacementRule(source: "ай фон", target: "iPhone"),
        EnglishReplacementRule(source: "ай пад", target: "iPad"),
        EnglishReplacementRule(source: "мак бук", target: "MacBook"),
        EnglishReplacementRule(source: "ю туб", target: "YouTube"),
        EnglishReplacementRule(source: "ю тьюб", target: "YouTube"),
        EnglishReplacementRule(source: "фейс тайм", target: "FaceTime"),
        EnglishReplacementRule(source: "фэйс тайм", target: "FaceTime"),
        EnglishReplacementRule(source: "тест флайт", target: "TestFlight"),
        EnglishReplacementRule(source: "войс овер", target: "VoiceOver"),
        EnglishReplacementRule(source: "клод сонет", target: "Claude Sonnet"),
        EnglishReplacementRule(source: "клод опус", target: "Claude Opus"),
        EnglishReplacementRule(source: "gemini четыре гидроген", target: "Gemini 4 Hydrogen"),
        EnglishReplacementRule(source: "джемини четыре гидроген", target: "Gemini 4 Hydrogen"),
        EnglishReplacementRule(source: "gemini 4 гидроген", target: "Gemini 4 Hydrogen"),
        EnglishReplacementRule(source: "джемини 4 гидроген", target: "Gemini 4 Hydrogen"),
        EnglishReplacementRule(source: "gemini четыре. не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini четыре не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini четыре неон", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джемини четыре. не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джемини четыре не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джемини четыре неон", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini 4. не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini 4, не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini 4 не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini 4. неон", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini 4 неон", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джемини 4. не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джемини 4 не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джемини 4. неон", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джемини 4 неон", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini не он", target: "Gemini Neon"),
        EnglishReplacementRule(source: "джемини не он", target: "Gemini Neon"),
        EnglishReplacementRule(source: "gemini неон", target: "Gemini Neon"),
        EnglishReplacementRule(source: "джемини неон", target: "Gemini Neon"),
        EnglishReplacementRule(source: "джиминай четыре. не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джиминай, четыре не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джиминай четыре не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джиминай 4. не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джиминай 4 не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "джиминай не он", target: "Gemini Neon"),
        EnglishReplacementRule(source: "gemini, четыре не он", target: "Gemini 4 Neon"),
        EnglishReplacementRule(source: "gemini, четыре", target: "Gemini 4"),
        EnglishReplacementRule(source: "джемини, четыре", target: "Gemini 4"),
        EnglishReplacementRule(source: "джиминай, четыре", target: "Gemini 4"),
        EnglishReplacementRule(source: "джиминай четыре", target: "Gemini 4"),
        EnglishReplacementRule(source: "gemini четыре", target: "Gemini 4"),
        EnglishReplacementRule(source: "джемини четыре", target: "Gemini 4"),
        EnglishReplacementRule(source: "четыре гидроген", target: "4 Hydrogen"),
        EnglishReplacementRule(source: "четыре неон", target: "4 Neon"),
        EnglishReplacementRule(source: "эффорт экстра хай", target: "effort extra high"),
        EnglishReplacementRule(source: "эфорт экстра хай", target: "effort extra high"),
        EnglishReplacementRule(source: "эффорт медиум", target: "effort medium"),
        EnglishReplacementRule(source: "эфорт медиум", target: "effort medium"),
        EnglishReplacementRule(source: "эффорт лоу", target: "effort low"),
        EnglishReplacementRule(source: "эфорт лоу", target: "effort low"),
        EnglishReplacementRule(source: "эффорт хай", target: "effort high"),
        EnglishReplacementRule(source: "эфорт хай", target: "effort high"),
        EnglishReplacementRule(source: "экстра хай", target: "extra high"),
        EnglishReplacementRule(source: "экстра-хай", target: "extra high"),
        EnglishReplacementRule(source: "экстрахай", target: "extra high"),
        EnglishReplacementRule(source: "хаггинг фейс", target: "Hugging Face"),
        EnglishReplacementRule(source: "эм си пи", target: "MCP"),
        EnglishReplacementRule(source: "некст джей эс", target: "Next.js"),
        EnglishReplacementRule(source: "нод джей эс", target: "Node.js"),
        EnglishReplacementRule(source: "нод жс", target: "Node.js"),
        EnglishReplacementRule(source: "эйрподс про", target: "AirPods Pro"),
        EnglishReplacementRule(source: "аирподс про", target: "AirPods Pro"),
        EnglishReplacementRule(source: "эирподс про", target: "AirPods Pro"),
        EnglishReplacementRule(source: "макбук про", target: "MacBook Pro"),
        EnglishReplacementRule(source: "мак бук про", target: "MacBook Pro"),
        EnglishReplacementRule(source: "кэнон пауэршот", target: "Canon PowerShot"),
        EnglishReplacementRule(source: "кенон пауэршот", target: "Canon PowerShot"),
        EnglishReplacementRule(source: "кэнон павершот", target: "Canon PowerShot"),
        EnglishReplacementRule(source: "бульвар депо", target: "Boulevard Depo"),
        EnglishReplacementRule(source: "булевард депо", target: "Boulevard Depo"),
        EnglishReplacementRule(source: "вай ти длп", target: "yt-dlp"),
        EnglishReplacementRule(source: "ютуб длп", target: "yt-dlp"),
        EnglishReplacementRule(source: "систем ктл", target: "systemctl"),
        EnglishReplacementRule(source: "систем си ти эл", target: "systemctl"),
        EnglishReplacementRule(source: "ти си пи", target: "TCP"),
        EnglishReplacementRule(source: "ю ди пи", target: "UDP"),
        EnglishReplacementRule(source: "кью ар", target: "QR"),
        EnglishReplacementRule(source: "арч линукс", target: "Arch Linux", matchRussianCases: true),
        EnglishReplacementRule(source: "арчлинукс", target: "Arch Linux", matchRussianCases: true),
        EnglishReplacementRule(source: "систем д", target: "systemd"),
        EnglishReplacementRule(source: "систем ди", target: "systemd"),
        EnglishReplacementRule(source: "пип икс", target: "pipx", matchRussianCases: true),
        EnglishReplacementRule(source: "кланг формат", target: "clang-format", matchRussianCases: true),
        EnglishReplacementRule(source: "кланг-формат", target: "clang-format", matchRussianCases: true),
        EnglishReplacementRule(source: "клэнг формат", target: "clang-format", matchRussianCases: true),
        EnglishReplacementRule(source: "клэнг-формат", target: "clang-format", matchRussianCases: true),
        EnglishReplacementRule(source: "нетворк менеджер", target: "NetworkManager", matchRussianCases: true),
        EnglishReplacementRule(source: "нетворк-менеджер", target: "NetworkManager", matchRussianCases: true),
        EnglishReplacementRule(source: "нэтворк менеджер", target: "NetworkManager", matchRussianCases: true),
        EnglishReplacementRule(source: "майн крафт", target: "Minecraft", matchRussianCases: true),

        // Single-word unambiguous brands, tools, OS, protocols, macOS apps & services
        EnglishReplacementRule(source: "антигравити", target: "Antigravity"),
        EnglishReplacementRule(source: "антропик", target: "Anthropic"),
        EnglishReplacementRule(source: "джемини", target: "Gemini"),
        EnglishReplacementRule(source: "джиминай", target: "Gemini"),
        EnglishReplacementRule(source: "джеминай", target: "Gemini"),
        EnglishReplacementRule(source: "геминай", target: "Gemini"),
        EnglishReplacementRule(source: "неон", target: "Neon"),
        EnglishReplacementRule(source: "гидроген", target: "Hydrogen"),
        EnglishReplacementRule(source: "хайдроген", target: "Hydrogen"),
        EnglishReplacementRule(source: "хайдроджен", target: "Hydrogen"),
        EnglishReplacementRule(source: "гидроджен", target: "Hydrogen"),
        EnglishReplacementRule(source: "эффорт", target: "effort", matchRussianCases: true),
        EnglishReplacementRule(source: "эфорт", target: "effort", matchRussianCases: true),
        EnglishReplacementRule(source: "медиум", target: "medium", matchRussianCases: true),
        EnglishReplacementRule(source: "мэдиум", target: "medium", matchRussianCases: true),
        EnglishReplacementRule(source: "лоу", target: "low"),
        EnglishReplacementRule(source: "хай", target: "high"),
        EnglishReplacementRule(source: "дипсик", target: "DeepSeek"),
        EnglishReplacementRule(source: "перплексити", target: "Perplexity"),
        EnglishReplacementRule(source: "миджорни", target: "Midjourney"),
        EnglishReplacementRule(source: "копайлот", target: "Copilot"),
        EnglishReplacementRule(source: "оллама", target: "Ollama"),
        EnglishReplacementRule(source: "виндсерф", target: "Windsurf"),
        EnglishReplacementRule(source: "клод", target: "Claude", matchRussianCases: true),
        EnglishReplacementRule(source: "гпт", target: "ChatGPT"),
        EnglishReplacementRule(source: "гитхаб", target: "GitHub", matchRussianCases: true),
        EnglishReplacementRule(source: "гитлаб", target: "GitLab", matchRussianCases: true),
        EnglishReplacementRule(source: "икскод", target: "Xcode", matchRussianCases: true),
        EnglishReplacementRule(source: "экскод", target: "Xcode", matchRussianCases: true),
        EnglishReplacementRule(source: "свифт", target: "Swift", matchRussianCases: true),
        EnglishReplacementRule(source: "пайтон", target: "Python", matchRussianCases: true),
        EnglishReplacementRule(source: "питон", target: "Python", matchRussianCases: true),
        EnglishReplacementRule(source: "раст", target: "Rust", matchRussianCases: true),
        EnglishReplacementRule(source: "тайпскрипт", target: "TypeScript", matchRussianCases: true),
        EnglishReplacementRule(source: "джаваскрипт", target: "JavaScript", matchRussianCases: true),
        EnglishReplacementRule(source: "джава", target: "Java"),
        EnglishReplacementRule(source: "джаве", target: "Java"),
        EnglishReplacementRule(source: "джаву", target: "Java"),
        EnglishReplacementRule(source: "котлин", target: "Kotlin", matchRussianCases: true),
        EnglishReplacementRule(source: "голанг", target: "Go", matchRussianCases: true),
        EnglishReplacementRule(source: "голэнг", target: "Go", matchRussianCases: true),
        EnglishReplacementRule(source: "сишарп", target: "C#", matchRussianCases: true),
        EnglishReplacementRule(source: "фшарп", target: "F#"),
        EnglishReplacementRule(source: "пхп", target: "PHP"),
        EnglishReplacementRule(source: "пэхапэ", target: "PHP"),
        EnglishReplacementRule(source: "руби", target: "Ruby"),
        EnglishReplacementRule(source: "дарт", target: "Dart", matchRussianCases: true),
        EnglishReplacementRule(source: "зиг", target: "Zig", matchRussianCases: true),
        EnglishReplacementRule(source: "хаскель", target: "Haskell"),
        EnglishReplacementRule(source: "хаскеле", target: "Haskell"),
        EnglishReplacementRule(source: "хаскелл", target: "Haskell", matchRussianCases: true),
        EnglishReplacementRule(source: "эрланг", target: "Erlang", matchRussianCases: true),
        EnglishReplacementRule(source: "кложур", target: "Clojure", matchRussianCases: true),
        EnglishReplacementRule(source: "окамл", target: "OCaml"),
        EnglishReplacementRule(source: "перл", target: "Perl", matchRussianCases: true),
        EnglishReplacementRule(source: "луа", target: "Lua"),
        EnglishReplacementRule(source: "паскаль", target: "Pascal"),
        EnglishReplacementRule(source: "паскале", target: "Pascal"),
        EnglishReplacementRule(source: "делфи", target: "Delphi"),
        EnglishReplacementRule(source: "дельфи", target: "Delphi"),
        EnglishReplacementRule(source: "ассемблер", target: "Assembly", matchRussianCases: true),
        EnglishReplacementRule(source: "баш", target: "Bash", matchRussianCases: true),
        EnglishReplacementRule(source: "зш", target: "Zsh"),
        EnglishReplacementRule(source: "пауэршелл", target: "PowerShell"),
        EnglishReplacementRule(source: "павершелл", target: "PowerShell"),
        EnglishReplacementRule(source: "солидити", target: "Solidity"),
        EnglishReplacementRule(source: "груви", target: "Groovy"),
        EnglishReplacementRule(source: "фортран", target: "Fortran", matchRussianCases: true),
        EnglishReplacementRule(source: "кобол", target: "COBOL"),
        EnglishReplacementRule(source: "матлаб", target: "MATLAB", matchRussianCases: true),
        EnglishReplacementRule(source: "реакт", target: "React", matchRussianCases: true),
        EnglishReplacementRule(source: "докер", target: "Docker", matchRussianCases: true),
        EnglishReplacementRule(source: "кубернетес", target: "Kubernetes"),
        EnglishReplacementRule(source: "кубернетис", target: "Kubernetes"),
        EnglishReplacementRule(source: "джейсон", target: "JSON"),
        EnglishReplacementRule(source: "джэйсон", target: "JSON"),
        EnglishReplacementRule(source: "маркдаун", target: "Markdown"),
        EnglishReplacementRule(source: "супабейз", target: "Supabase"),
        EnglishReplacementRule(source: "супабэйз", target: "Supabase"),
        EnglishReplacementRule(source: "файрбейз", target: "Firebase"),
        EnglishReplacementRule(source: "фаербейз", target: "Firebase"),
        EnglishReplacementRule(source: "версел", target: "Vercel"),
        EnglishReplacementRule(source: "версель", target: "Vercel"),
        EnglishReplacementRule(source: "клаудфлер", target: "Cloudflare"),
        EnglishReplacementRule(source: "клаудфлэр", target: "Cloudflare"),
        EnglishReplacementRule(source: "тейлвинд", target: "Tailwind"),
        EnglishReplacementRule(source: "тэйлвинд", target: "Tailwind"),
        EnglishReplacementRule(source: "энджинкс", target: "Nginx"),
        EnglishReplacementRule(source: "инжинкс", target: "Nginx"),
        EnglishReplacementRule(source: "апи", target: "API"),
        EnglishReplacementRule(source: "эпиай", target: "API"),
        EnglishReplacementRule(source: "ссх", target: "SSH"),
        EnglishReplacementRule(source: "хтмл", target: "HTML"),
        EnglishReplacementRule(source: "цсс", target: "CSS"),
        EnglishReplacementRule(source: "пдф", target: "PDF"),
        EnglishReplacementRule(source: "юарэл", target: "URL"),
        EnglishReplacementRule(source: "урл", target: "URL"),
        EnglishReplacementRule(source: "вайфай", target: "Wi-Fi"),
        EnglishReplacementRule(source: "блютуз", target: "Bluetooth"),
        EnglishReplacementRule(source: "блютус", target: "Bluetooth"),
        EnglishReplacementRule(source: "випиэн", target: "VPN"),
        EnglishReplacementRule(source: "впн", target: "VPN"),
        EnglishReplacementRule(source: "лльм", target: "LLM"),
        EnglishReplacementRule(source: "ллм", target: "LLM"),
        EnglishReplacementRule(source: "макос", target: "macOS"),
        EnglishReplacementRule(source: "макось", target: "macOS"),
        EnglishReplacementRule(source: "макоси", target: "macOS"),
        EnglishReplacementRule(source: "айос", target: "iOS", matchRussianCases: true),
        EnglishReplacementRule(source: "айпадос", target: "iPadOS"),
        EnglishReplacementRule(source: "вотчос", target: "watchOS"),
        EnglishReplacementRule(source: "айфон", target: "iPhone", matchRussianCases: true),
        EnglishReplacementRule(source: "айпад", target: "iPad", matchRussianCases: true),
        EnglishReplacementRule(source: "макбук", target: "MacBook", matchRussianCases: true),
        EnglishReplacementRule(source: "эйрподс", target: "AirPods", matchRussianCases: true),
        EnglishReplacementRule(source: "аирподс", target: "AirPods", matchRussianCases: true),
        EnglishReplacementRule(source: "эирподс", target: "AirPods", matchRussianCases: true),
        EnglishReplacementRule(source: "эйрдроп", target: "AirDrop", matchRussianCases: true),
        EnglishReplacementRule(source: "аирдроп", target: "AirDrop", matchRussianCases: true),
        EnglishReplacementRule(source: "эирдроп", target: "AirDrop", matchRussianCases: true),
        EnglishReplacementRule(source: "айклауд", target: "iCloud", matchRussianCases: true),
        EnglishReplacementRule(source: "фейстайм", target: "FaceTime"),
        EnglishReplacementRule(source: "фэйстайм", target: "FaceTime"),
        EnglishReplacementRule(source: "аймесседж", target: "iMessage"),
        EnglishReplacementRule(source: "аймессадж", target: "iMessage"),
        EnglishReplacementRule(source: "спотлайт", target: "Spotlight", matchRussianCases: true),
        EnglishReplacementRule(source: "кичейн", target: "Keychain"),
        EnglishReplacementRule(source: "кейчейн", target: "Keychain"),
        EnglishReplacementRule(source: "хомбрю", target: "Homebrew"),
        EnglishReplacementRule(source: "хоумбрю", target: "Homebrew"),
        EnglishReplacementRule(source: "тестфлайт", target: "TestFlight"),
        EnglishReplacementRule(source: "войсовер", target: "VoiceOver"),
        EnglishReplacementRule(source: "рейкаст", target: "Raycast"),
        EnglishReplacementRule(source: "рэйкаст", target: "Raycast"),
        EnglishReplacementRule(source: "сеттингс", target: "Settings"),
        EnglishReplacementRule(source: "сэттингс", target: "Settings"),
        EnglishReplacementRule(source: "сетингс", target: "Settings"),
        EnglishReplacementRule(source: "сэтингс", target: "Settings"),
        EnglishReplacementRule(source: "мейл", target: "Mail"),
        EnglishReplacementRule(source: "мэйл", target: "Mail"),
        EnglishReplacementRule(source: "джимейл", target: "Gmail", matchRussianCases: true),
        EnglishReplacementRule(source: "джимэйл", target: "Gmail", matchRussianCases: true),
        EnglishReplacementRule(source: "гмейл", target: "Gmail", matchRussianCases: true),
        EnglishReplacementRule(source: "гмэйл", target: "Gmail", matchRussianCases: true),
        EnglishReplacementRule(source: "пассворд", target: "Password"),
        EnglishReplacementRule(source: "пасворд", target: "Password"),
        EnglishReplacementRule(source: "пэссворд", target: "Password"),
        EnglishReplacementRule(source: "пэсворд", target: "Password"),
        EnglishReplacementRule(source: "пассвордс", target: "Passwords"),
        EnglishReplacementRule(source: "пасвордс", target: "Passwords"),
        EnglishReplacementRule(source: "мьюзик", target: "Music"),
        EnglishReplacementRule(source: "мюзик", target: "Music"),
        EnglishReplacementRule(source: "клок", target: "Clock"),
        EnglishReplacementRule(source: "саппорт", target: "Support", matchRussianCases: true),
        EnglishReplacementRule(source: "сапорт", target: "Support", matchRussianCases: true),
        EnglishReplacementRule(source: "эппл", target: "Apple"),
        EnglishReplacementRule(source: "эпл", target: "Apple"),
        EnglishReplacementRule(source: "гугл", target: "Google", matchRussianCases: true),
        EnglishReplacementRule(source: "ютуб", target: "YouTube", matchRussianCases: true),
        EnglishReplacementRule(source: "ютьюб", target: "YouTube", matchRussianCases: true),
        EnglishReplacementRule(source: "телеграм", target: "Telegram", matchRussianCases: true),
        EnglishReplacementRule(source: "телеграмм", target: "Telegram", matchRussianCases: true),
        EnglishReplacementRule(source: "ватсап", target: "WhatsApp", matchRussianCases: true),
        EnglishReplacementRule(source: "вотсап", target: "WhatsApp", matchRussianCases: true),
        EnglishReplacementRule(source: "ватсапп", target: "WhatsApp", matchRussianCases: true),
        EnglishReplacementRule(source: "вотсапп", target: "WhatsApp", matchRussianCases: true),
        EnglishReplacementRule(source: "вацап", target: "WhatsApp", matchRussianCases: true),
        EnglishReplacementRule(source: "воцап", target: "WhatsApp", matchRussianCases: true),
        EnglishReplacementRule(source: "дискорд", target: "Discord", matchRussianCases: true),
        EnglishReplacementRule(source: "слак", target: "Slack", matchRussianCases: true),
        EnglishReplacementRule(source: "слэк", target: "Slack", matchRussianCases: true),
        EnglishReplacementRule(source: "ноушен", target: "Notion", matchRussianCases: true),
        EnglishReplacementRule(source: "ноушн", target: "Notion", matchRussianCases: true),
        EnglishReplacementRule(source: "фигма", target: "Figma"),
        EnglishReplacementRule(source: "фигме", target: "Figma"),
        EnglishReplacementRule(source: "фигму", target: "Figma"),
        EnglishReplacementRule(source: "спотифай", target: "Spotify"),
        EnglishReplacementRule(source: "спотифае", target: "Spotify"),
        EnglishReplacementRule(source: "спотифая", target: "Spotify"),
        EnglishReplacementRule(source: "спотифаю", target: "Spotify"),
        EnglishReplacementRule(source: "спотифаем", target: "Spotify"),
        EnglishReplacementRule(source: "инстаграм", target: "Instagram", matchRussianCases: true),
        EnglishReplacementRule(source: "инстаграмм", target: "Instagram", matchRussianCases: true),
        EnglishReplacementRule(source: "тикток", target: "TikTok", matchRussianCases: true),
        EnglishReplacementRule(source: "линкедин", target: "LinkedIn", matchRussianCases: true),
        EnglishReplacementRule(source: "линкдин", target: "LinkedIn", matchRussianCases: true),
        EnglishReplacementRule(source: "реддит", target: "Reddit", matchRussianCases: true),
        EnglishReplacementRule(source: "редит", target: "Reddit", matchRussianCases: true),
        EnglishReplacementRule(source: "твиттер", target: "Twitter", matchRussianCases: true),
        EnglishReplacementRule(source: "твитер", target: "Twitter", matchRussianCases: true),
        EnglishReplacementRule(source: "нетфликс", target: "Netflix", matchRussianCases: true),
        EnglishReplacementRule(source: "нэтфликс", target: "Netflix", matchRussianCases: true),
        EnglishReplacementRule(source: "твич", target: "Twitch", matchRussianCases: true),
        EnglishReplacementRule(source: "твитч", target: "Twitch", matchRussianCases: true),
        EnglishReplacementRule(source: "стим", target: "Steam", matchRussianCases: true),
        EnglishReplacementRule(source: "пейпал", target: "PayPal"),
        EnglishReplacementRule(source: "пэйпал", target: "PayPal"),
        EnglishReplacementRule(source: "убер", target: "Uber", matchRussianCases: true),
        EnglishReplacementRule(source: "амазон", target: "Amazon", matchRussianCases: true),
        EnglishReplacementRule(source: "эйрбиэнби", target: "Airbnb"),
        EnglishReplacementRule(source: "аирбиэнби", target: "Airbnb"),
        EnglishReplacementRule(source: "файрфокс", target: "Firefox"),
        EnglishReplacementRule(source: "фаерфокс", target: "Firefox"),
        EnglishReplacementRule(source: "джира", target: "Jira"),
        EnglishReplacementRule(source: "джире", target: "Jira"),
        EnglishReplacementRule(source: "конфлюенс", target: "Confluence"),
        EnglishReplacementRule(source: "трелло", target: "Trello"),
        EnglishReplacementRule(source: "сафари", target: "Safari"),
        EnglishReplacementRule(source: "файндер", target: "Finder", matchRussianCases: true),
        EnglishReplacementRule(source: "виндовс", target: "Windows"),
        EnglishReplacementRule(source: "виндоус", target: "Windows"),
        EnglishReplacementRule(source: "линукс", target: "Linux", matchRussianCases: true),
        EnglishReplacementRule(source: "убунту", target: "Ubuntu"),
        // Personal apps, network, hardware & brands (Stage 6 + Telegram 192k analysis)
        EnglishReplacementRule(source: "арч", target: "Arch Linux", matchRussianCases: true),
        EnglishReplacementRule(source: "системд", target: "systemd", matchRussianCases: true),
        EnglishReplacementRule(source: "системди", target: "systemd"),
        EnglishReplacementRule(source: "пипикс", target: "pipx", matchRussianCases: true),
        EnglishReplacementRule(source: "клангформат", target: "clang-format", matchRussianCases: true),
        EnglishReplacementRule(source: "нетворкменеджер", target: "NetworkManager", matchRussianCases: true),
        EnglishReplacementRule(source: "майнкрафт", target: "Minecraft", matchRussianCases: true),
        EnglishReplacementRule(source: "роблокс", target: "Roblox", matchRussianCases: true),
        EnglishReplacementRule(source: "симс", target: "Sims", matchRussianCases: true),
        EnglishReplacementRule(source: "пинтерест", target: "Pinterest", matchRussianCases: true),
        EnglishReplacementRule(source: "пинтерэст", target: "Pinterest", matchRussianCases: true),
        EnglishReplacementRule(source: "озон", target: "Ozon", matchRussianCases: true),
        EnglishReplacementRule(source: "авито", target: "Avito"),
        EnglishReplacementRule(source: "вайлдберриз", target: "Wildberries"),
        EnglishReplacementRule(source: "вайлдбериз", target: "Wildberries"),
        EnglishReplacementRule(source: "вайлдберрис", target: "Wildberries"),
        EnglishReplacementRule(source: "вайлдберис", target: "Wildberries"),
        EnglishReplacementRule(source: "вб", target: "WB"),
        EnglishReplacementRule(source: "вэбэ", target: "WB"),
        EnglishReplacementRule(source: "анидеск", target: "AnyDesk"),
        EnglishReplacementRule(source: "энидеск", target: "AnyDesk"),
        EnglishReplacementRule(source: "энидэск", target: "AnyDesk"),
        EnglishReplacementRule(source: "зеротир", target: "ZeroTier", matchRussianCases: true),
        EnglishReplacementRule(source: "зиротир", target: "ZeroTier", matchRussianCases: true),
        EnglishReplacementRule(source: "тейлскейл", target: "Tailscale", matchRussianCases: true),
        EnglishReplacementRule(source: "тэйлскейл", target: "Tailscale", matchRussianCases: true),
        EnglishReplacementRule(source: "хистерия", target: "Hysteria"),
        EnglishReplacementRule(source: "хапп", target: "Happ"),
        EnglishReplacementRule(source: "хэпп", target: "Happ"),
        EnglishReplacementRule(source: "уюплюс", target: "uYouPlus"),
        EnglishReplacementRule(source: "ююплюс", target: "uYouPlus"),
        EnglishReplacementRule(source: "найк", target: "Nike", matchRussianCases: true),
        EnglishReplacementRule(source: "асикс", target: "ASICS", matchRussianCases: true),
        EnglishReplacementRule(source: "сяоми", target: "Xiaomi"),
        EnglishReplacementRule(source: "ксяоми", target: "Xiaomi"),
        EnglishReplacementRule(source: "секвойя", target: "Sequoia"),
        EnglishReplacementRule(source: "секвоя", target: "Sequoia"),
        EnglishReplacementRule(source: "модринт", target: "Modrinth", matchRussianCases: true),
        EnglishReplacementRule(source: "гостмейн", target: "Ghostemane"),
        EnglishReplacementRule(source: "гостмэйн", target: "Ghostemane"),
        EnglishReplacementRule(source: "гостман", target: "Ghostemane"),
        EnglishReplacementRule(source: "кьюар", target: "QR"),
        EnglishReplacementRule(source: "куар", target: "QR"),
    ]

    /// Additional technical/CLI vocabulary automatically applied in IDE & Terminal apps.
    static let ideRules: [EnglishReplacementRule] = [
        EnglishReplacementRule(source: "код ревью", target: "code review"),
        EnglishReplacementRule(source: "юнит тест", target: "unit test"),
        EnglishReplacementRule(source: "си эл ай", target: "CLI"),
        EnglishReplacementRule(source: "эс ди кей", target: "SDK"),
        EnglishReplacementRule(source: "эс кью эл", target: "SQL"),
        EnglishReplacementRule(source: "гитхаб экшенс", target: "GitHub Actions"),
        EnglishReplacementRule(source: "гит", target: "git", matchRussianCases: true),
        EnglishReplacementRule(source: "коммит", target: "commit", matchRussianCases: true),
        EnglishReplacementRule(source: "мердж", target: "merge"),
        EnglishReplacementRule(source: "ребейз", target: "rebase", matchRussianCases: true),
        EnglishReplacementRule(source: "чекаут", target: "checkout"),
        EnglishReplacementRule(source: "дифф", target: "diff", matchRussianCases: true),
        EnglishReplacementRule(source: "деплой", target: "deploy"),
        EnglishReplacementRule(source: "дебаг", target: "debug", matchRussianCases: true),
        EnglishReplacementRule(source: "регекс", target: "regex"),
        EnglishReplacementRule(source: "ямл", target: "YAML"),
        EnglishReplacementRule(source: "постгрес", target: "PostgreSQL", matchRussianCases: true),
        EnglishReplacementRule(source: "редис", target: "Redis", matchRussianCases: true),
        EnglishReplacementRule(source: "бэкенд", target: "backend", matchRussianCases: true),
        EnglishReplacementRule(source: "бекенд", target: "backend", matchRussianCases: true),
        EnglishReplacementRule(source: "фронтенд", target: "frontend", matchRussianCases: true),
        EnglishReplacementRule(source: "эндпоинт", target: "endpoint", matchRussianCases: true),
        EnglishReplacementRule(source: "стектрейс", target: "stacktrace", matchRussianCases: true),
        EnglishReplacementRule(source: "линтер", target: "linter", matchRussianCases: true),
        EnglishReplacementRule(source: "асинк", target: "async"),
        EnglishReplacementRule(source: "эвейт", target: "await"),
        EnglishReplacementRule(source: "сдк", target: "SDK"),
        EnglishReplacementRule(source: "скл", target: "SQL"),
        EnglishReplacementRule(source: "силай", target: "CLI"),
        // Personal CLI & Linux tools (Stage 6)
        EnglishReplacementRule(source: "судо", target: "sudo"),
        EnglishReplacementRule(source: "пакман", target: "pacman", matchRussianCases: true),
        EnglishReplacementRule(source: "пэкман", target: "pacman", matchRussianCases: true),
        EnglishReplacementRule(source: "ффмпег", target: "ffmpeg"),
        EnglishReplacementRule(source: "эфэфмпег", target: "ffmpeg"),
        EnglishReplacementRule(source: "греп", target: "grep"),
        EnglishReplacementRule(source: "грэп", target: "grep"),
        EnglishReplacementRule(source: "системктл", target: "systemctl", matchRussianCases: true),
        EnglishReplacementRule(source: "эрсинк", target: "rsync"),
        EnglishReplacementRule(source: "арсинк", target: "rsync"),
        EnglishReplacementRule(source: "пайпвайр", target: "PipeWire"),
        EnglishReplacementRule(source: "пайпваер", target: "PipeWire"),
        EnglishReplacementRule(source: "курл", target: "curl"),
        EnglishReplacementRule(source: "кёрл", target: "curl"),
        EnglishReplacementRule(source: "тисипи", target: "TCP"),
        EnglishReplacementRule(source: "юдипи", target: "UDP"),
        // IDE-only tech homonyms (never replaced in general/messenger ordinary Russian speech)
        EnglishReplacementRule(source: "аур", target: "AUR", matchRussianCases: true, scope: .ide),
        EnglishReplacementRule(source: "запрет", target: "zapret", matchRussianCases: true, scope: .ide),
        EnglishReplacementRule(source: "фабрик", target: "Fabric", matchRussianCases: true, scope: .ide),
        EnglishReplacementRule(source: "вим", target: "vim", matchRussianCases: true, scope: .ide),
        EnglishReplacementRule(source: "гном", target: "GNOME", matchRussianCases: true, scope: .ide),
    ]

    /// Additional chat/messenger vocabulary (now included globally alongside built-in and IDE rules).
    static let messengerRules: [EnglishReplacementRule] = [
        EnglishReplacementRule(source: "асап", target: "ASAP"),
        EnglishReplacementRule(source: "имхо", target: "IMHO"),
        EnglishReplacementRule(source: "лол", target: "LOL"),
        EnglishReplacementRule(source: "дм", target: "DM"),
    ]

    /// Unified built-in ruleset (individual rules can restrict `scope` to `.ide` or `.messenger`).
    static let allBuiltInRules: [EnglishReplacementRule] = builtInRules + ideRules + messengerRules

    static func builtInRules(for profile: AppContextProfile) -> [EnglishReplacementRule] {
        allBuiltInRules.filter { $0.scope.matches(profile) }
    }

    /// Curated global English/Latin terms always mixed into CTC 110M Vocabulary Boosting across all apps.
    static let globalBoostTerms: [VocabularyBoostCandidate] = [
        // Everyday services & social
        VocabularyBoostCandidate(text: "YouTube", aliases: ["youtube"]),
        VocabularyBoostCandidate(text: "Reddit", aliases: ["reddit"]),
        VocabularyBoostCandidate(text: "Telegram", aliases: ["telegram"]),
        VocabularyBoostCandidate(text: "WhatsApp", aliases: ["whatsapp"]),
        VocabularyBoostCandidate(text: "Instagram", aliases: ["instagram"]),
        VocabularyBoostCandidate(text: "TikTok", aliases: ["tiktok"]),
        VocabularyBoostCandidate(text: "Yandex Go", aliases: []),
        VocabularyBoostCandidate(text: "Spotify", aliases: []),
        VocabularyBoostCandidate(text: "Discord", aliases: []),
        VocabularyBoostCandidate(text: "Slack", aliases: []),
        VocabularyBoostCandidate(text: "Notion", aliases: []),
        VocabularyBoostCandidate(text: "Figma", aliases: []),
        VocabularyBoostCandidate(text: "Netflix", aliases: []),
        VocabularyBoostCandidate(text: "Twitch", aliases: []),
        VocabularyBoostCandidate(text: "Gmail", aliases: []),
        VocabularyBoostCandidate(text: "Google", aliases: []),
        VocabularyBoostCandidate(text: "Google Chrome", aliases: []),
        VocabularyBoostCandidate(text: "Google Maps", aliases: []),
        VocabularyBoostCandidate(text: "LinkedIn", aliases: []),
        VocabularyBoostCandidate(text: "Twitter", aliases: []),
        // macOS / Apple apps & everyday system words
        VocabularyBoostCandidate(text: "App Store", aliases: []),
        VocabularyBoostCandidate(text: "Settings", aliases: []),
        VocabularyBoostCandidate(text: "Mail", aliases: []),
        VocabularyBoostCandidate(text: "Safari", aliases: []),
        VocabularyBoostCandidate(text: "Password", aliases: ["Passwords"]),
        VocabularyBoostCandidate(text: "Music", aliases: ["Apple Music"]),
        VocabularyBoostCandidate(text: "Clock", aliases: []),
        VocabularyBoostCandidate(text: "Support", aliases: []),
        VocabularyBoostCandidate(text: "Finder", aliases: []),
        VocabularyBoostCandidate(text: "Spotlight", aliases: []),
        VocabularyBoostCandidate(text: "AirDrop", aliases: []),
        VocabularyBoostCandidate(text: "iCloud", aliases: []),
        VocabularyBoostCandidate(text: "FaceTime", aliases: []),
        VocabularyBoostCandidate(text: "iMessage", aliases: []),
        VocabularyBoostCandidate(text: "Keychain", aliases: []),
        VocabularyBoostCandidate(text: "Apple", aliases: []),
        VocabularyBoostCandidate(text: "Apple Pay", aliases: []),
        VocabularyBoostCandidate(text: "macOS", aliases: []),
        VocabularyBoostCandidate(text: "iOS", aliases: []),
        VocabularyBoostCandidate(text: "iPhone", aliases: []),
        VocabularyBoostCandidate(text: "iPad", aliases: []),
        VocabularyBoostCandidate(text: "MacBook", aliases: []),
        VocabularyBoostCandidate(text: "AirPods", aliases: []),
        VocabularyBoostCandidate(text: "Wi-Fi", aliases: ["wifi"]),
        VocabularyBoostCandidate(text: "Bluetooth", aliases: []),
        // AI & Developer tools
        VocabularyBoostCandidate(text: "ChatGPT", aliases: ["chat gpt"]),
        VocabularyBoostCandidate(text: "OpenAI", aliases: []),
        VocabularyBoostCandidate(text: "Claude", aliases: ["Claude Code"]),
        VocabularyBoostCandidate(text: "Anthropic", aliases: []),
        VocabularyBoostCandidate(text: "Gemini", aliases: []),
        VocabularyBoostCandidate(text: "Gemini 4 Hydrogen", aliases: ["Hydrogen"]),
        VocabularyBoostCandidate(text: "Gemini 4 Neon", aliases: ["Neon"]),
        VocabularyBoostCandidate(text: "effort", aliases: []),
        VocabularyBoostCandidate(text: "low", aliases: []),
        VocabularyBoostCandidate(text: "medium", aliases: []),
        VocabularyBoostCandidate(text: "high", aliases: []),
        VocabularyBoostCandidate(text: "extra high", aliases: []),
        VocabularyBoostCandidate(text: "DeepSeek", aliases: []),
        VocabularyBoostCandidate(text: "Perplexity", aliases: []),
        VocabularyBoostCandidate(text: "Antigravity", aliases: ["anti-gravity", "anti-graviti"]),
        VocabularyBoostCandidate(text: "Copilot", aliases: []),
        VocabularyBoostCandidate(text: "GitHub", aliases: []),
        VocabularyBoostCandidate(text: "GitLab", aliases: []),
        VocabularyBoostCandidate(text: "Xcode", aliases: []),
        VocabularyBoostCandidate(text: "VS Code", aliases: []),
        VocabularyBoostCandidate(text: "Swift", aliases: []),
        VocabularyBoostCandidate(text: "SwiftUI", aliases: []),
        VocabularyBoostCandidate(text: "Python", aliases: []),
        VocabularyBoostCandidate(text: "Rust", aliases: []),
        VocabularyBoostCandidate(text: "Go", aliases: []),
        VocabularyBoostCandidate(text: "Java", aliases: []),
        VocabularyBoostCandidate(text: "Kotlin", aliases: []),
        VocabularyBoostCandidate(text: "C++", aliases: []),
        VocabularyBoostCandidate(text: "C#", aliases: []),
        VocabularyBoostCandidate(text: "Objective-C", aliases: []),
        VocabularyBoostCandidate(text: "PHP", aliases: []),
        VocabularyBoostCandidate(text: "Ruby", aliases: []),
        VocabularyBoostCandidate(text: "Dart", aliases: []),
        VocabularyBoostCandidate(text: "Zig", aliases: []),
        VocabularyBoostCandidate(text: "Haskell", aliases: []),
        VocabularyBoostCandidate(text: "Lua", aliases: []),
        VocabularyBoostCandidate(text: "Bash", aliases: []),
        VocabularyBoostCandidate(text: "Zsh", aliases: []),
        VocabularyBoostCandidate(text: "PowerShell", aliases: []),
        VocabularyBoostCandidate(text: "Solidity", aliases: []),
        VocabularyBoostCandidate(text: "MATLAB", aliases: []),
        VocabularyBoostCandidate(text: "Assembly", aliases: []),
        VocabularyBoostCandidate(text: "TypeScript", aliases: []),
        VocabularyBoostCandidate(text: "JavaScript", aliases: []),
        VocabularyBoostCandidate(text: "React", aliases: []),
        VocabularyBoostCandidate(text: "Docker", aliases: []),
        VocabularyBoostCandidate(text: "Kubernetes", aliases: []),
        VocabularyBoostCandidate(text: "PostgreSQL", aliases: []),
        VocabularyBoostCandidate(text: "Redis", aliases: []),
        VocabularyBoostCandidate(text: "JSON", aliases: []),
        VocabularyBoostCandidate(text: "YAML", aliases: []),
        VocabularyBoostCandidate(text: "API", aliases: []),
        VocabularyBoostCandidate(text: "SDK", aliases: []),
        VocabularyBoostCandidate(text: "CLI", aliases: []),
        VocabularyBoostCandidate(text: "SQL", aliases: []),
        VocabularyBoostCandidate(text: "SSH", aliases: []),
        VocabularyBoostCandidate(text: "VPN", aliases: []),
        VocabularyBoostCandidate(text: "URL", aliases: []),
        VocabularyBoostCandidate(text: "LLM", aliases: []),
        VocabularyBoostCandidate(text: "MCP", aliases: []),
        VocabularyBoostCandidate(text: "Homebrew", aliases: []),
        VocabularyBoostCandidate(text: "Windows", aliases: []),
        VocabularyBoostCandidate(text: "Linux", aliases: []),
        // Personal CLI, network, apps & brands (Stage 6)
        VocabularyBoostCandidate(text: "sudo", aliases: []),
        VocabularyBoostCandidate(text: "pacman", aliases: []),
        VocabularyBoostCandidate(text: "AnyDesk", aliases: []),
        VocabularyBoostCandidate(text: "ffmpeg", aliases: []),
        VocabularyBoostCandidate(text: "ZeroTier", aliases: []),
        VocabularyBoostCandidate(text: "Tailscale", aliases: []),
        VocabularyBoostCandidate(text: "yt-dlp", aliases: []),
        VocabularyBoostCandidate(text: "grep", aliases: []),
        VocabularyBoostCandidate(text: "systemctl", aliases: []),
        VocabularyBoostCandidate(text: "rsync", aliases: []),
        VocabularyBoostCandidate(text: "PipeWire", aliases: []),
        VocabularyBoostCandidate(text: "curl", aliases: []),
        VocabularyBoostCandidate(text: "TCP", aliases: []),
        VocabularyBoostCandidate(text: "UDP", aliases: []),
        VocabularyBoostCandidate(text: "QR", aliases: []),
        VocabularyBoostCandidate(text: "Hysteria", aliases: []),
        VocabularyBoostCandidate(text: "Happ", aliases: []),
        VocabularyBoostCandidate(text: "uYouPlus", aliases: []),
        VocabularyBoostCandidate(text: "AirPods Pro", aliases: []),
        VocabularyBoostCandidate(text: "MacBook Pro", aliases: []),
        VocabularyBoostCandidate(text: "Xiaomi", aliases: []),
        VocabularyBoostCandidate(text: "Nike", aliases: []),
        VocabularyBoostCandidate(text: "ASICS", aliases: []),
        VocabularyBoostCandidate(text: "Sequoia", aliases: []),
        VocabularyBoostCandidate(text: "Modrinth", aliases: []),
        VocabularyBoostCandidate(text: "Canon PowerShot", aliases: []),
        VocabularyBoostCandidate(text: "Boulevard Depo", aliases: []),
        VocabularyBoostCandidate(text: "Ghostemane", aliases: []),
        // Linux / Dev / CLI & Brands / Games (Telegram 192k analysis)
        VocabularyBoostCandidate(text: "Arch Linux", aliases: ["Arch"]),
        VocabularyBoostCandidate(text: "systemd", aliases: []),
        VocabularyBoostCandidate(text: "pipx", aliases: []),
        VocabularyBoostCandidate(text: "clang-format", aliases: []),
        VocabularyBoostCandidate(text: "NetworkManager", aliases: []),
        VocabularyBoostCandidate(text: "Minecraft", aliases: []),
        VocabularyBoostCandidate(text: "Roblox", aliases: []),
        VocabularyBoostCandidate(text: "Sims", aliases: []),
        VocabularyBoostCandidate(text: "Pinterest", aliases: []),
        VocabularyBoostCandidate(text: "Ozon", aliases: []),
        VocabularyBoostCandidate(text: "Avito", aliases: []),
        VocabularyBoostCandidate(text: "Wildberries", aliases: []),
        VocabularyBoostCandidate(text: "WB", aliases: []),
        VocabularyBoostCandidate(text: "Steam", aliases: []),
        VocabularyBoostCandidate(text: "AUR", aliases: [], scope: .ide),
        VocabularyBoostCandidate(text: "zapret", aliases: [], scope: .ide),
        VocabularyBoostCandidate(text: "Fabric", aliases: [], scope: .ide),
        VocabularyBoostCandidate(text: "vim", aliases: [], scope: .ide),
        VocabularyBoostCandidate(text: "GNOME", aliases: [], scope: .ide),
    ]

    /// Parses user-defined rules in format `слово = Word` or `слово -> Word`, one per line.
    static func parseCustomRules(_ text: String) -> [EnglishReplacementRule] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var result: [EnglishReplacementRule] = []
        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            let parts: [String]
            if let range = line.range(of: "->") {
                parts = [String(line[..<range.lowerBound]), String(line[range.upperBound...])]
            } else if let range = line.range(of: "=") {
                parts = [String(line[..<range.lowerBound]), String(line[range.upperBound...])]
            } else {
                continue
            }

            let source = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let target = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.isEmpty, !target.isEmpty else { continue }
            result.append(EnglishReplacementRule(source: source, target: target))
        }
        return result
    }

    private static let regexCacheLock = NSLock()
    private static var regexCache: [String: NSRegularExpression] = [:]
    private static let russianCaseEndingsPattern = "ами|ями|ом|ем|ов|ев|ам|ям|ах|ях|а|я|у|ю|е|и|ы"

    static func compiledRegex(for source: String, matchRussianCases: Bool = false) -> NSRegularExpression? {
        let key = "\(matchRussianCases ? "1" : "0")|\(source.localizedLowercase)"
        regexCacheLock.lock()
        if let cached = regexCache[key] {
            regexCacheLock.unlock()
            return cached
        }
        regexCacheLock.unlock()

        let escapedSource = NSRegularExpression.escapedPattern(for: source)
            .replacingOccurrences(of: " ", with: #"\s+"#)
        let suffixPattern = matchRussianCases ? "(?:\(russianCaseEndingsPattern))?" : ""
        let pattern = #"(?<![\p{L}\p{N}_])"# + escapedSource + suffixPattern + #"(?![\p{L}\p{N}_])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        regexCacheLock.lock()
        regexCache[key] = regex
        regexCacheLock.unlock()
        return regex
    }

    /// Applies ordered rules using cached regexes and collision-free sentinel placeholders so shorter rules
    /// cannot cascade and overwrite replacements produced by longer or higher-priority rules.
    static func applyRules(_ ordered: [EnglishReplacementRule], to text: String) -> String {
        let extracted = applyRulesWithPlaceholders(ordered, to: text)
        return restorePlaceholders(extracted.placeholders, in: extracted.text)
    }

    private static let placeholderRegexCS = try? NSRegularExpression(
        pattern: #"vp(?:rep|snip)[0-9a-f]{8}x\d+tok"#,
        options: []
    )
    private static let placeholderRegexCI = try? NSRegularExpression(
        pattern: #"vp(?:rep|snip)[0-9a-f]{8}x\d+tok"#,
        options: [.caseInsensitive]
    )

    static func applyRulesWithPlaceholders(
        _ ordered: [EnglishReplacementRule],
        to text: String
    ) -> (text: String, placeholders: [(token: String, value: String)]) {
        guard !text.isEmpty, !ordered.isEmpty else { return (text, []) }

        let lowerInput = text.lowercased()
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        var output = text
        var placeholders: [(token: String, value: String)] = []
        for rule in ordered {
            let lowerSource = rule.source.lowercased()
            if !lowerSource.contains(" ") {
                guard lowerInput.contains(lowerSource) else { continue }
            } else {
                let parts = lowerSource.split(whereSeparator: { $0.isWhitespace })
                guard parts.allSatisfy({ lowerInput.contains($0) }) else { continue }
            }
            guard let regex = compiledRegex(for: rule.source, matchRussianCases: rule.matchRussianCases) else {
                continue
            }
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            guard regex.firstMatch(in: output, options: [], range: range) != nil else {
                continue
            }
            let token = "vprep\(nonce)x\(placeholders.count)tok"
            placeholders.append((token: token, value: rule.target))
            output = regex.stringByReplacingMatches(in: output, options: [], range: range, withTemplate: token)
        }
        return (output, placeholders)
    }

    static func restorePlaceholders(
        _ placeholders: [(token: String, value: String)],
        in text: String,
        caseInsensitive: Bool = false
    ) -> String {
        guard !placeholders.isEmpty else { return text }
        if placeholders.count == 1 {
            let item = placeholders[0]
            return text.replacingOccurrences(
                of: item.token,
                with: item.value,
                options: caseInsensitive ? .caseInsensitive : []
            )
        }
        var map: [String: String] = [:]
        map.reserveCapacity(placeholders.count)
        for item in placeholders {
            let key = caseInsensitive ? item.token.lowercased() : item.token
            map[key] = item.value
        }
        let regexOpt = caseInsensitive ? placeholderRegexCI : placeholderRegexCS
        guard let regex = regexOpt else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        var result = ""
        result.reserveCapacity(text.count)
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                result += nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            let matched = nsText.substring(with: match.range)
            let lookupKey = caseInsensitive ? matched.lowercased() : matched
            result += map[lookupKey] ?? matched
            cursor = match.range.location + match.range.length
        }
        if cursor < nsText.length {
            result += nsText.substring(from: cursor)
        }
        return result
    }

    static func apply(
        to text: String,
        customRulesText: String = "",
        profile: AppContextProfile = .general
    ) -> String {
        guard !text.isEmpty else { return text }

        let customRules = parseCustomRules(customRulesText)
        // Profile-aware built-in dictionary; custom rules always win on same lowercased source
        var mergedBySource: [String: EnglishReplacementRule] = [:]
        for rule in builtInRules(for: profile) {
            mergedBySource[rule.source.localizedLowercase] = rule
        }
        for rule in customRules {
            mergedBySource[rule.source.localizedLowercase] = rule
        }

        // Longest phrases first so multi-word rules match before single words
        let ordered = mergedBySource.values.sorted {
            if $0.source.count != $1.source.count {
                return $0.source.count > $1.source.count
            }
            return $0.source < $1.source
        }

        let output = applyRules(ordered, to: text)
        return PhoneticEnglishMatcher.apply(to: output, extraRules: customRules, profile: profile)
    }
}
