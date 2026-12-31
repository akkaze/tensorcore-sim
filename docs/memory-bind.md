# 另一种通道绑定：layout 定通道

> `--dram-bind layout` 让通道先定、地址再适配。默认那条「地址定通道」的路见
> [元素到通道](memory-parallelism.md)。

上面那套是默认的 `--dram-bind interleave`：通道号是**地址的函数**，一次 miss 的连续
$N_{ch}$ 条 line 依次落进 $N_{ch}$ 个控制器。所以它不是单控制器时的权宜之计——只要通道多于
一个，它就是多通道下的地址解码方式。

`--dram-bind layout` 把因果反过来：**layout 先决定通道，地址再去适配**。每个 layout 组
（一次 issue 的那一段，例如 `channel` / `token` / `skewed` 切出来的一片）固定属于控制器
`group % N_ch`，并在这台控制器里拿到一段独占的地址，组内所有 line 的通道位因此完全相同。

<figure class="fig">
  <img class="fig-light" src="../assets/bind-slice.svg" alt="两种绑定的地址位切分对比：同样的 7 bit 高位、3 bit 通道位、6 bit line 内字节。interleave 下第 k 条和第 k+1 条 line 只有通道位从 000 变成 001；layout 下通道位两行都是 000，变的是高位（slab 期号从 0000000 变成 0000001）">
  <img class="fig-dark" src="../assets/bind-slice-dark.svg" alt="两种绑定的地址位切分对比：同样的 7 bit 高位、3 bit 通道位、6 bit line 内字节。interleave 下第 k 条和第 k+1 条 line 只有通道位从 000 变成 001；layout 下通道位两行都是 000，变的是高位（slab 期号从 0000000 变成 0000001）">
</figure>

两行对照着看：位段位置一样，变的那三位不一样。这不是巧合——slab 宽就是
$K=B_{tx}2^{i}$，所以 $c=\lfloor a/slab\rfloor \bmod N_{ch}$ 和按行轮转交错的
$ch$ 是同一位段上的同一次运算，**两条路共用一个解码函数**，差别只在谁决定这三位：
interleave 是地址先分配、通道号被算出来；layout 是通道先定、地址必须落进那个通道的 slab，
所以同一组的 line 在地址上可以不连续。

slab 宽由 $i$ 派生：脉动实现按阵列最长边把它抬到「一组正好落进一个 slab」（组内 line
连号，图上的 `期号` 就是 slab 轮次）；$i=0$ 时一条 line 一个 slab，也就是上图画的这种。

这条路的门槛写在配置校验里：必须是 blocked 布局（`channel` / `token` / `skewed`）、至少两个
通道，且不能再给 `--dram-interleave-bits`（slab 宽由它派生）。代价是布局变成形状专用的——
换一个不 block 的布局，「一组」就没法整段钉在一个通道上了。片上那层是同一套逻辑，只是把
$K$ 换成 bank 字宽 $W_b$。
