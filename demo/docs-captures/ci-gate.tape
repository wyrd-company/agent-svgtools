Output "/tmp/agent-svgtools-ci-gate-raw.gif"

Set Shell "bash"
Set Theme "Catppuccin Mocha"
Set FontSize 18
Set Width 1140
Set Height 760
Set Padding 24
Set TypingSpeed 20ms
Set Framerate 20

Hide
Type "cd docs/user/examples && export PS1='$ '" Enter
Wait+Screen@10s /\$ /
Type "clear" Enter
Sleep 300ms
Show

Type "agent-svgtools judge owl.png final.svg --foreground --threshold 65" Enter
Wait+Screen@15s /passed: true/
Sleep 800ms
Type "echo exit=$?" Enter
Wait+Screen@10s /exit=0/
Sleep 1200ms
Type "agent-svgtools judge owl.png final.svg --foreground --threshold 80 --format json" Enter
Wait+Screen@15s /"passed":false/
Sleep 800ms
Type "echo exit=$?" Enter
Wait+Screen@10s /exit=2/
Sleep 500ms

Screenshot "docs/user/assets/ci-gate.png"
Sleep 2s
