# 管道与 consuming read
printf 'alpha\nbeta\ngamma\n' | while read line; do
  echo "[$line]"
done
