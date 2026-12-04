# 变量、默认展开、命令替换与算术
X=MoonShell
Y="$X fixture"
Z=$(printf sub)
printf '%s|%s|%s|%s\n' "$Y" "$Z" "${MISSING:-fallback}" "$((2 + 3 * 4))"
