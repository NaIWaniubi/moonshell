# here-doc 参数展开与 <<- 去 tab
X=world
cat <<EOF
hello $X
EOF
cat <<-END
	indented
	END
