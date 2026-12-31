# Rust API：功能计算

> `Arithmetic` trait 与 `Pe`：与时序仿真并行的一套功能正确实现，用来核对混合精度结果。
> 时序侧的字段口径见[统计与错误](api-output.md)。

除了时序仿真，`sim` 模块还暴露了一套**功能正确**的 GEMM/点积计算，用 `Arithmetic`
trait 描述 PE 的乘加行为，可用于验证混合精度结果或做单元测试。

```rust
use tensorcore_sim::sim::{gemm, dot, Arithmetic, Fp16xInt4, Fp32, F16, I4, Pe};

// 同质 fp32 GEMM
let a = [1.0f32, 2.0, 3.0, 4.0, 5.0, 6.0];   // 2x3
let b = [7.0f32, 8.0, 9.0, 10.0, 11.0, 12.0]; // 3x2 (row-major)
let c = gemm::<Fp32>(&a, &b, 2, 3, 2);
assert_eq!(c, vec![58.0, 64.0, 139.0, 154.0]);

// 混合精度：fp16 激活 × int4 权重 → f32 累加器
let a16 = [F16::from_f32(1.0), F16::from_f32(2.0), F16::from_f32(3.0),
           F16::from_f32(4.0), F16::from_f32(5.0), F16::from_f32(6.0)];
let b4 = [I4::new(7), I4::new(-8), I4::new(7), I4::new(-8), I4::new(7), I4::new(-8)];
let c = gemm::<Fp16xInt4>(&a16, &b4, 2, 3, 2);
// C[0,0] = 1*7+2*7+3*7 = 42; C[0,1] = 1*(-8)+2*(-8)+3*(-8) = -48
assert!(c.iter().zip([42.0, -48.0, 105.0, -120.0]).all(|(&x, e)| (x - e).abs() < 1e-2));
```

## `Arithmetic` trait

```rust
pub trait Arithmetic {
    type A;      // 激活类型
    type B;      // 权重类型
    type Prod;   // 乘积类型
    type Acc;    // 累加器类型
    fn zero() -> Self::Acc;
    fn mul(a: Self::A, b: Self::B) -> Self::Prod;
    fn add(acc: Self::Acc, prod: Self::Prod) -> Self::Acc;
    fn mac(acc: Self::Acc, a: Self::A, b: Self::B) -> Self::Acc {
        Self::add(acc, Self::mul(a, b))
    }
}
```

四个关联类型相互独立，因此 `Fp16xInt4` 的 `A = F16`、`B = I4`、`Acc = f32`。
内置实现：`Fp32`、`Fp64`、`I32`、`Fp16`、`Fp16xInt4`、`Int8xInt4`、`Mx`。
自定义只需实现 `mul` 与 `add`，`mac` 有默认体。

`Mx` 的元素类型是 `MxElem { format, bits, scale }`：格式与 block 的 `E8M0`
缩放都参与解码，`MxElem::value()` 给出乘法器看到的数值，因此三族的 MX 结果都能
用它做数值核对：

```rust
use tensorcore_sim::sim::{dot, Mx, MxElem};
use tensorcore_sim::MxFormat;

// fp4 的全部 16 个码值自点积：正负各半，平方和为 137（缩放 2^0）
let block: Vec<MxElem> = (0u8..16)
    .map(|bits| MxElem::new(MxFormat::Fp4E2M1, bits, 0x7f))
    .collect();
assert_eq!(dot::<Mx>(&block, &block), 137.0);
```

## `Pe` 与辅助函数

- `Pe<A: Arithmetic>::mac(a, b)`：向累加器写入一次乘加。
- `Pe::accumulator() -> A::Acc` / `Pe::reset()`：读取 / 清零累加器。
- `gemm<A>(a, b, m, k, n)`：完整 GEMM（B 为 k×n 行主序）。
- `dot<A>(a, b)`：单 PE 点积。

## 元素类型

| 类型 | 说明 | 关键方法 |
|------|------|----------|
| `F16(u16)` | IEEE binary16 | `from_f32` / `to_f32`（round-to-nearest-even） |
| `I4(i8)` | signed 4-bit，`new()` 自动 clamp 到 `[-8, 7]` | `to_i32` / `to_f32` |
