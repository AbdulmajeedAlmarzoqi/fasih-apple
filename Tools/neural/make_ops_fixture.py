"""Builds Tests/FasihNeuralTests/Fixtures/ops.onnx and ops.json: one small ONNX graph that uses every operator
CNeural runs, in the forms the neural voices' models use them (and a few more: strides, dilations, negative steps
and pads, broadcasting both ways, an If with an outer value), with seeded inputs and ONNX Runtime's outputs.
FasihNeuralTests runs it with CNeural (as downloaded, and prepared) and compares.

usage: python -I make_ops_fixture.py <fixtures folder>     (needs numpy, onnx and onnxruntime)"""
import json, os, sys
import numpy as np
import onnx
import onnxruntime as ort
from onnx import TensorProto as T, helper as h, numpy_helper as nh

rng = np.random.default_rng(22)
out_dir = sys.argv[1]
inits, nodes, outputs = [], [], []


def init(name, arr):
    inits.append(nh.from_array(np.asarray(arr), name))
    return name


def node(op, ins, out, **attrs):
    nodes.append(h.make_node(op, ins, [out], **attrs))
    return out


def output(name, elem=T.FLOAT):
    outputs.append(h.make_tensor_value_info(name, elem, None))


f32 = lambda *s: rng.standard_normal(s).astype(np.float32)
inputs = {"x": f32(1, 6, 10), "y": f32(1, 10, 6), "a4": f32(2, 1, 3, 4), "b3": f32(5, 4, 2),
          "ids": np.array([[3, 0, 7, 19, 2]], np.int64), "spk": np.array([2], np.int32)}
graph_inputs = [h.make_tensor_value_info("x", T.FLOAT, [1, 6, "L"]), h.make_tensor_value_info("y", T.FLOAT, [1, 10, 6]),
                h.make_tensor_value_info("a4", T.FLOAT, [2, 1, 3, 4]), h.make_tensor_value_info("b3", T.FLOAT, [5, 4, 2]),
                h.make_tensor_value_info("ids", T.INT64, [1, "N"]), h.make_tensor_value_info("spk", T.INT32, [1])]

# convolutions
output(node("Conv", ["x", init("w_full", f32(4, 6, 3)), init("b_full", f32(4))], "conv_full", pads=[1, 1], kernel_shape=[3]))
output(node("Conv", ["x", init("w_dw", f32(6, 1, 5)), init("b_dw", f32(6))], "conv_depthwise", group=6, pads=[2, 2], kernel_shape=[5]))
output(node("Conv", ["x", init("w_s2", f32(3, 6, 3))], "conv_strided", strides=[2], dilations=[2], pads=[2, 1], kernel_shape=[3]))
output(node("Conv", ["x", init("w_g2", f32(4, 3, 3))], "conv_grouped", group=2, pads=[1, 1], kernel_shape=[3]))
output(node("Conv", ["x", init("w_1x1", f32(5, 6, 1)), init("b_1x1", f32(5))], "conv_pointwise", kernel_shape=[1]))
output(node("ConvTranspose", ["x", init("w_t", f32(6, 2, 4)), init("b_t", f32(2))], "conv_transpose", strides=[2], pads=[1, 1], kernel_shape=[4]))
output(node("ConvTranspose", ["x", init("w_t2", f32(6, 1, 8))], "conv_transpose_istft", strides=[4], kernel_shape=[8]))
# products
output(node("MatMul", ["y", init("w_mm", f32(6, 7))], "matmul"))
output(node("MatMul", ["a4", "b3"], "matmul_batched"))
output(node("MatMul", [node("Transpose", ["x"], "xT", perm=[0, 2, 1]), node("Transpose", ["xT"], "xTT", perm=[0, 2, 1])], "matmul_gram"))
# normalisation
output(node("LayerNormalization", ["y", init("ln_s", f32(6)), init("ln_b", f32(6))], "layernorm", axis=-1, epsilon=1e-5))
output(node("LayerNormalization", ["a4", init("ln_s2", f32(3, 4))], "layernorm_2d", axis=-2, epsilon=1e-6))
output(node("Softmax", ["y"], "softmax_last", axis=-1))
output(node("Softmax", ["y"], "softmax_middle", axis=1))
# movement
output(node("Transpose", ["x"], "transpose_201", perm=[2, 0, 1]))
output(node("Transpose", ["a4"], "transpose_1203", perm=[1, 2, 0, 3]))
output(node("Gather", [init("emb", f32(20, 4)), "ids"], "gather_embedding"))
output(node("Gather", ["x", init("g_idx", np.array([3, -1], np.int64))], "gather_axis1", axis=1))
output(node("Gather", [init("spk_emb", f32(4, 3)), "spk"], "gather_int32"))
output(node("Slice", ["x", init("s_st", np.array([1, 0], np.int64)), init("s_en", np.array([5, 99], np.int64)),
                       init("s_ax", np.array([1, 2], np.int64)), init("s_sp", np.array([1, 2], np.int64))], "slice_steps"))
output(node("Slice", ["x", init("s2_st", np.array([9], np.int64)), init("s2_en", np.array([2], np.int64)),
                       init("s2_ax", np.array([-1], np.int64)), init("s2_sp", np.array([-3], np.int64))], "slice_backwards"))
output(node("Slice", ["x", init("s3_st", np.array([-4], np.int64)),
                       init("s3_en", np.array([9223372036854775807], np.int64)), init("s3_ax", np.array([2], np.int64))], "slice_to_end"))
output(node("Pad", ["x", init("pads", np.array([0, 1, 2, 0, 0, -1], np.int64)), init("pad_v", np.array(0.5, np.float32))], "pad", mode="constant"))
output(node("Concat", ["x", "x", "conv_depthwise"], "concat", axis=2))
output(node("Reshape", ["x", init("shape", np.array([0, -1, 5], np.int64))], "reshape"))
output(node("Squeeze", [node("Unsqueeze", ["y", init("uq", np.array([0, 3], np.int64))], "unsq"), init("sq", np.array([0], np.int64))], "unsqueeze_squeeze"))
output(node("Expand", [node("Slice", ["x", init("e_st", np.array([0], np.int64)), init("e_en", np.array([1], np.int64)),
                                      init("e_ax", np.array([1], np.int64))], "x1"), init("e_sh", np.array([3, 6, 1], np.int64))], "expand"))
output(node("Tile", ["y", init("reps", np.array([2, 1, 3], np.int64))], "tile"))
output(node("Identity", ["y"], "identity"))
# shapes and integers (MixerTTS's length regulator works like this)
L = node("Gather", [node("Shape", ["x"], "shape_x"), init("two", np.array(2, np.int64))], "len_x", axis=0)
output(node("Range", [init("r0", np.array(0, np.int64)), L, init("r1", np.array(1, np.int64))], "range_int"), T.INT64)
output(node("Range", [init("rf0", np.array(0.5, np.float32)), init("rf1", np.array(3.0, np.float32)), init("rf2", np.array(0.75, np.float32))], "range_float"))
output(node("Shape", ["a4"], "shape_part", start=1, end=-1), T.INT64)
output(node("CumSum", ["ids", init("cs_ax", np.array(1, np.int64))], "cumsum_int"), T.INT64)
output(node("CumSum", ["ids", init("cs_ax2", np.array(-1, np.int64))], "cumsum_exclusive_reverse", exclusive=1, reverse=1), T.INT64)
output(node("CumSum", ["x", init("cs_ax3", np.array(2, np.int64))], "cumsum_float"))
output(node("ConstantOfShape", [node("Shape", ["y"], "shape_y")], "const_of_shape", value=h.make_tensor("v", T.INT64, [1], [7])), T.INT64)
output(node("ReduceSum", ["x", init("rs_ax", np.array([2], np.int64))], "reduce_sum", keepdims=0))
output(node("ReduceMax", ["ids"], "reduce_max_all", keepdims=0), T.INT64)
output(node("ReduceMean", ["y"], "reduce_mean", axes=[-1]))
output(node("ReduceSum", ["ids", init("rs_ax2", np.array([1], np.int64))], "reduce_sum_int", keepdims=1), T.INT64)
# elementwise, broadcasting both ways
bias = init("bias10", f32(10))
col = init("col6", f32(6, 1))
output(node("Add", [bias, "x"], "add_bias_first"))
output(node("Sub", ["x", col], "sub_column"))
output(node("Mul", [col, "x"], "mul_column_first"))
output(node("Div", ["x", node("Add", [node("Abs", [col], "abs_col"), init("one", np.array(1.0, np.float32))], "denom")], "div"))
output(node("Pow", ["x", init("two_f", np.array(2.0, np.float32))], "pow2"))
output(node("Pow", [node("Abs", ["x"], "abs_x"), init("p13", np.array(1.3, np.float32))], "pow_general"))
output(node("Sqrt", ["abs_x"], "sqrt"))
for op in ["Exp", "Erf", "Relu", "Floor", "Sin", "Cos", "Neg", "Tanh", "Sigmoid"]:
    output(node(op, ["y"], op.lower()))
output(node("Clip", ["x", init("cmin", np.array(-0.5, np.float32)), init("cmax", np.array(0.7, np.float32))], "clip"))
output(node("Clip", ["x", "", init("cmax2", np.array(0.1, np.float32))], "clip_max_only"))
pos = node("Greater", ["x", init("zero", np.array(0.0, np.float32))], "positive")
output(node("Where", [pos, "x", node("Mul", ["x", init("tenth", np.array(0.1, np.float32))], "x_small")], "where"))
output(node("Cast", [node("Mul", ["x", init("three", np.array(3.0, np.float32))], "x3")], "cast_trunc", to=T.INT64), T.INT64)
output(node("Cast", ["ids"], "cast_float", to=T.FLOAT))
output(node("Cast", ["positive"], "cast_bool", to=T.FLOAT))
seven = init("seven", np.array(7, np.int64))
output(node("Cast", [node("Equal", ["ids", seven], "eq")], "equal", to=T.FLOAT))
output(node("Cast", [node("Less", ["ids", seven], "lt")], "less", to=T.FLOAT))
output(node("Cast", [node("LessOrEqual", ["ids", seven], "le")], "less_equal", to=T.FLOAT))
output(node("Cast", [node("GreaterOrEqual", ["ids", seven], "ge")], "greater_equal", to=T.FLOAT))
output(node("Cast", [node("And", ["lt", node("Not", ["eq"], "ne")], "and_")], "and", to=T.FLOAT))
output(node("Cast", [node("Or", ["eq", "ge"], "or_")], "or", to=T.FLOAT))
output(node("Div", ["cumsum_int", init("two_i", np.array(2, np.int64))], "div_int"), T.INT64)
# If: a branch with its own constant and an outer value
cond = node("Greater", [node("ReduceSum", ["x"], "sum_all", keepdims=0), init("big", np.array(1e9, np.float32))], "cond")
then_g = h.make_graph([h.make_node("Constant", [], ["c_then"], value=h.make_tensor("ct", T.FLOAT, [], [2.0])),
                       h.make_node("Mul", ["x", "c_then"], ["r_then"])], "then", [], [h.make_tensor_value_info("r_then", T.FLOAT, None)])
else_g = h.make_graph([h.make_node("Constant", [], ["c_else"], value=h.make_tensor("ce", T.FLOAT, [], [3.0])),
                       h.make_node("Sub", ["x", "c_else"], ["r_else"])], "else", [], [h.make_tensor_value_info("r_else", T.FLOAT, None)])
nodes.append(h.make_node("If", [cond], ["if"], then_branch=then_g, else_branch=else_g))
output("if")

graph = h.make_graph(nodes, "cneural_ops", graph_inputs, outputs, inits)
model = h.make_model(graph, opset_imports=[h.make_opsetid("", 17)], producer_name="Fasih")
model.ir_version = 8
# (outputs carry no shapes, which onnx.checker wants; ONNX Runtime checks the graph when it loads it)
path = os.path.join(out_dir, "ops.onnx")
onnx.save(model, path)
sess = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
names = [o.name for o in sess.get_outputs()]
res = sess.run(names, inputs)


def enc(a):
    a = np.asarray(a)
    t = {np.dtype(np.float32): "float", np.dtype(np.int64): "int64", np.dtype(np.int32): "int32", np.dtype(np.bool_): "bool"}[a.dtype]
    return {"type": t, "dims": list(a.shape), "values": a.reshape(-1).tolist() if t != "bool" else a.reshape(-1).astype(int).tolist()}


json.dump({"onnxruntime": ort.__version__, "inputs": [dict(name=i.name, **enc(inputs[i.name])) for i in sess.get_inputs()],
           "outputs": [dict(name=n, **enc(r)) for n, r in zip(names, res)]},
          open(os.path.join(out_dir, "ops.json"), "w"), separators=(",", ":"))
print(len(names), "outputs,", os.path.getsize(path), "bytes of model")
