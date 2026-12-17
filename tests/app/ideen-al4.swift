// Fixes from the list "Mac app A-L" (17.12.2026), batch 4: apps that are never quit.
import Foundation

func suite_ideen_al4() {
    for id in ["net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty", "com.microsoft.VSCode", "dev.zed.Zed", "com.docker.docker", "dev.orbstack.OrbStack"] {
        expect("al4: \(id) is never quit", QuitApps.allowed(id), false)
    }
    expect("al4: a plain app still can be", QuitApps.allowed("com.example.notes"), true)
}
