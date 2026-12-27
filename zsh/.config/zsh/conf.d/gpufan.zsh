# Fan de la GPU (amdgpu): gpufan-max, gpufan-auto, gpufan-status.
# Se activa solo si hay una GPU amdgpu con control de fan (hoy, el desktop).

() {
  local n
  for n in /sys/class/hwmon/hwmon*/name(N); do
    [[ $(<$n) == amdgpu && -e ${n:h}/pwm1_enable ]] && return 0
  done
  return 1
} || return 0

# 0 RPM con pwm alto = fan trabado o desconectado (ya paso: un cable lo frenaba)
_gpufan() {
  local n
  for n in /sys/class/hwmon/hwmon*/name(N); do
    [[ $(<$n) == amdgpu && -e ${n:h}/pwm1_enable ]] || continue
    if [[ $1 == max ]]; then
      sudo sh -c 'echo 1 > "$1/pwm1_enable" && echo 255 > "$1/pwm1"' sh ${n:h} || return
    elif [[ $1 == auto ]]; then
      sudo sh -c 'echo 2 > "$1/pwm1_enable"' sh ${n:h} || return
    fi
    print "modo=$(<${n:h}/pwm1_enable) (1=manual 2=auto) pwm=$(<${n:h}/pwm1)/255 rpm=$(<${n:h}/fan1_input) temp=$(( $(<${n:h}/temp1_input) / 1000 ))°C"
    return
  done
  print -u2 "gpufan: no encuentro una GPU amdgpu con control de fan"; return 1
}
gpufan-max()    { _gpufan max }
gpufan-auto()   { _gpufan auto }
gpufan-status() { _gpufan status }
