// seqlock_seq.dart — 共享参数块奇偶 seqlock 序号纯函数（APP1-03）。
//
// 协议：奇数 = 写入中，偶数 = 稳定。发布者采纳既有块的 seq 时，
// 若上一写者在奇数态中断（崩溃/抛错），原样采纳会让后续 begin/end
// 的奇偶永久反转（读者永远拒绝或在写入中采信）。采纳时归一到偶数，
// begin 恒置奇、end 恒置偶，与 ASIO 发布者 (x+1)|1 同口径。

/// 采纳既有 seq：奇数推进到下一偶数，偶数原样。
int adoptedSeqlockSeq(int seq) => seq.isOdd ? seq + 1 : seq;

/// 进入写入态：恒为奇数（即使上一跨度异常停在奇数）。
int beginSeqlockSeq(int seq) => (seq + 1) | 1;

/// 离开写入态：恒为偶数。
int endSeqlockSeq(int seq) => seq.isOdd ? seq + 1 : seq + 2;
