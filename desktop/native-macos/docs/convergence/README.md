# Uni Native 0.7.0 Convergence

基线来自 `bd2e347c36c85a3ef0b4a4e13c394416fe2ba76c` 的审计。当前工作使用完整、部分、缺失、待验、缺陷、外部阻塞和排除状态。基线快照与校验值一并保存，更新时只编辑 `acceptance.json`，引用产品提交和新的确切证据。

```sh
python3 desktop/native-macos/docs/convergence/generate.py <output-directory>
```

此命令从基线及验收记录生成四张实时矩阵、剩余任务及可直接打开的独立 HTML 仪表盘。仪表盘仅供开发报告使用。

每个编号单独判断通过。跨维度相同产品点通过 `related` 记录，关联编号不会自动加分。基线排除条目保留原状态。

原审计遗漏的项目追加到 `supplemental.json`。它们使用新编号且单列，不占用原始分母与净增长。0.7.0 的第一批实测范围与截图对应编号在阶段交付报告中。
