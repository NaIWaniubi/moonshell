# 循环、条件、case、函数与返回码
i=0
while test $i -lt 3; do
  echo "i=$i"
  i=$((i + 1))
done
if false; then
  echo bad
elif true; then
  echo branch
else
  echo bad
fi
case b in
  a) echo bad ;;
  b) echo case ;;
  *) echo default ;;
esac
f() {
  echo before
  return 3
  echo after
}
f
echo "status=$?"
