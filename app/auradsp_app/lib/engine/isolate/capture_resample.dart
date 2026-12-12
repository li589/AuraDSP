/// Windows 捕获重采样消费钳制（APP1-62，纯函数）。
///
/// ratio>1 且 FIFO 浅时，produce 按 avail 公式可使
/// consumed = frac + produce*ratio 超过在仓帧数（例 _n=4、
/// ratio=2.9、produce=2 → consumed=5.8），旧 drop=floor 直接
/// 把深度减成负数、读游标越过未读帧。钳制 drop 到在仓帧数，
/// 钳制发生时分数游标归零（残差指向仓外帧，无意义）。
(int, double) captureResampleDrop({
  required double consumed,
  required int inFifo,
}) {
  if (inFifo <= 0 || consumed <= 0) return (0, 0);
  final drop = consumed.floor();
  if (drop > inFifo) return (inFifo, 0);
  return (drop, consumed - drop);
}
