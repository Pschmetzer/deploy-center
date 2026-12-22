// Claude in the video editor (app/VideoClaude*.swift): the prompts, the comparison of two cuts, the variants and
// which session works on a cut.
import Foundation

func suite_video_claude() {
    let path = "/tmp/demo/edit_decisions.json"
    expect("claude: the render prompt names the file", ClaudePrompt.render(path).contains(path), true)
    expect("claude: and survives the link", ClaudeOpen.url(prompt: ClaudePrompt.render(path)) != nil, true)
}
