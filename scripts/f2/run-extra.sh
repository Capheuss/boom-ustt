#!/usr/bin/env bash
# [boom-ustt] #64: the Linux runs that did not fit in run-final.sh, on a second F2 instance, unattended:
# Conservative's 557.xz_r (it timed out in spec9) and x264 on Conservative, STT and STT + Age Matrix.
# Results go to S3 under new names (nothing earlier is overwritten), then the instance powers off.
#
#   sudo systemd-run --unit=ustt-extra --uid=ubuntu --gid=ubuntu --setenv=HOME=/home/ubuntu --setenv=USER=ubuntu \
#     --working-directory=/home/ubuntu/boom-ustt-f2 /home/ubuntu/boom-ustt-f2/run-extra.sh TAG
set -u
H=/home/ubuntu/boom-ustt-f2
R=$H/runs
L=$R/progress.log
tag=${1:-extra}
CONS=conservative=agfi-01191b34c933aba7a
STT=stt=agfi-06c64a8c12945955b
AGE=agematrix=agfi-0743800ea08877847
mkdir -p "$R"
say() { echo "$(date -u '+%F %T') extra: $*" | tee -a "$L"; }
. ~/.f2_flow.env   # S3 bucket and team prefix, kept out of the repo
S3=s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status
push() { aws s3 cp "$L" "$S3/runs-$tag-progress.log" > /dev/null; }

say "start $tag"
[ -z "${SKIP_XZ:-}" ] && { LINUX_TAG=spec9-xz T_LINUX=7200 "$H/run-images.sh" --linux "$H/linux/spec-bin" "$H/linux/xz.img" "$CONS"; say "spec9-xz rc=$?"; push; }
LINUX_TAG=x264 T_LINUX=36000 "$H/run-images.sh" --linux "$H/linux/spec-bin" "$H/linux/x264.img" "$CONS" "$STT" "$AGE"
say "x264 rc=$?"
say "uploading and shutting down"
tar czf "$H/runs-$tag.tgz" -C "$H" runs
aws s3 cp "$H/runs-$tag.tgz" "$S3/runs-$tag.tgz" > /dev/null
push
echo done | aws s3 cp - "$S3/runs-$tag-done" > /dev/null
sudo shutdown -h +1
