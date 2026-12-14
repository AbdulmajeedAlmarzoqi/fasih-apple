// CNeural's graph runner (internal): the part of ONNX that the neural voices' models use, computed with
// Accelerate. A model is read from its .onnx file, or from the aligned copy fn_prepare_model writes (a "prepared"
// model), whose weights are used where they lie in the mapped file: clean memory, which the system does not count
// against a process (the speech extension's limit on iOS) and can take back under pressure.
//
// What is supported is what nipponjo's MixerTTS / FastPitch acoustic models, the Vocos vocoders and the English
// MixerTTS models need (opset 13 and 17, float32 with int64 / int32 / bool shapes and masks, 1-D convolutions). Any
// other operator, attribute or type is refused when the model is loaded, with its name in the error.
#ifndef CNEURAL_NN_H
#define CNEURAL_NN_H

#include <stddef.h>
#include <stdint.h>

#define NN_MAXRANK 8

// ONNX TensorProto.DataType values
enum { NN_F32 = 1, NN_U8 = 2, NN_I8 = 3, NN_I32 = 6, NN_I64 = 7, NN_BOOL = 9, NN_F64 = 11 };

/// A heap block shared by tensors (reshapes and the like are views of their input).
typedef struct nn_buf {
    int refs;
    void *data;
    size_t mapped;   // bytes mapped with mmap (large tensors), else 0 (malloc)
} nn_buf;

typedef struct nn_tensor {
    int dtype, rank;
    int64_t dims[NN_MAXRANK];
    int64_t count;
    void *data;
    nn_buf *buf;   // NULL: data the model or the caller owns (weights, constants, inputs)
    int set;
} nn_tensor;

enum {
    OP_NONE = 0,
    // elementwise, two inputs, broadcast
    OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_POW, OP_EQUAL, OP_LESS, OP_GREATER, OP_LESSEQ, OP_GREATEREQ, OP_AND, OP_OR,
    // elementwise, one input
    OP_NOT, OP_ERF, OP_EXP, OP_SQRT, OP_RELU, OP_FLOOR, OP_SIN, OP_COS, OP_NEG, OP_TANH, OP_SIGMOID, OP_ABS,
    OP_IDENTITY, OP_CAST, OP_CLIP,
    // compute
    OP_MATMUL, OP_CONV, OP_CONVT, OP_LAYERNORM, OP_SOFTMAX,
    // shape and data movement
    OP_TRANSPOSE, OP_RESHAPE, OP_UNSQUEEZE, OP_SQUEEZE, OP_CONCAT, OP_SLICE, OP_GATHER, OP_SHAPE, OP_CONSTANT,
    OP_CONSTOFSHAPE, OP_RANGE, OP_EXPAND, OP_TILE, OP_PAD, OP_WHERE, OP_CUMSUM,
    OP_REDUCESUM, OP_REDUCEMAX, OP_REDUCEMEAN,
    OP_IF,
    OP_COUNT
};

typedef struct nn_graph nn_graph;

typedef struct nn_node {
    int op;
    int nin, nout;
    int *in, *out;               // value ids; -1 for an optional input left out
    // attributes of the supported operators
    int64_t axis;
    int has_axis;
    float epsilon;
    int64_t group, kernel, stride, dilation, pad0, pad1, outpad;
    int to;                      // Cast
    int keepdims, noop_empty;
    int naxes, has_axes;         // axes given as an attribute (Reduce*, older Squeeze/Unsqueeze)
    int64_t axes[NN_MAXRANK];
    int exclusive, reverse, allowzero;
    int nperm;
    int64_t perm[NN_MAXRANK];
    int64_t shape_start, shape_end;  // Shape (opset 15)
    int has_shape_end;
    nn_tensor value;             // Constant, ConstantOfShape
    nn_graph *then_g, *else_g;   // If
    int *release;                // values no later node needs: released after this one
    int nrelease;
    int folded;                  // computed when the model was loaded (all its inputs are constant)
    unsigned donatable;          // inputs (bit k for input k) whose value no later node needs: an elementwise
                                 // operator may write its output over them
} nn_node;

struct nn_graph {
    nn_node *nodes;
    int nnodes;
    int *outputs;
    int noutputs;
};

typedef struct nn_model {
    const uint8_t *map;          // the model file, mapped read-only
    size_t map_len;
    const uint8_t *blob;         // a prepared model's aligned weights (inside map)
    size_t blob_len;
    int nvals, vcap;
    char **names;
    nn_tensor *vals;
    unsigned char *is_static;    // weights, constants, folded results: kept for the model's life
    nn_graph **def;              // the graph whose node makes a value (NULL for static values and inputs of If branches)
    int *hash;                   // name -> value id (open addressing)
    int hcap;
    nn_graph main;
    int ninputs;
    int *inputs;                 // the graph's inputs (initializers left out)
    int *input_dtype;
    void **owned;                // what the model allocated for its own values
    int nowned, ocap;
    size_t mapped_bytes, copied_bytes;
    char err[256];
    // the node running: its inputs, and those it may write over (donatable, and not shared with a view)
    nn_tensor **cur_in;
    unsigned donor;
} nn_model;

size_t nn_dtype_size(int dtype);
void nn_release(nn_tensor *t);
int nn_alloc(nn_tensor *t, int dtype, int rank, const int64_t *dims);
void nn_view(nn_tensor *out, const nn_tensor *in, int rank, const int64_t *dims);

/// Loads an .onnx file or a prepared model. NULL on failure, with the reason in err.
nn_model *nn_load(const char *path, char *err, size_t errlen);
void nn_free(nn_model *m);
int nn_find(const nn_model *m, const char *name);

/// Runs the model: inputs[k] for the graph's input k (count m->ninputs), outputs[k] for its output k, which the caller
/// releases with nn_release. 0 on success, else -1 with the reason in m->err.
int nn_run(nn_model *m, const nn_tensor *inputs, nn_tensor *outputs);

/// Executes one node (nn_ops.c); 0 on success.
int nn_exec(nn_model *m, nn_node *n, nn_tensor **in, nn_tensor *out);
int nn_op_from_name(const char *s, size_t len);
const char *nn_op_name(int op);

/// Writes the prepared copy of an .onnx model (nn_prepare.c).
int nn_prepare(const char *src, const char *dst, const uint8_t *sha256, char *err, size_t errlen);

// protobuf reading, shared by the loader and the preparer
typedef struct { const uint8_t *p, *e; } pb_t;
int pb_varint(pb_t *r, uint64_t *v);
int pb_key(pb_t *r, uint32_t *field, uint32_t *wire);
int pb_sub(pb_t *r, pb_t *sub);
int pb_skip(pb_t *r, uint32_t wire);

#define NN_FNM_MAGIC "FASIHNN1"
#define NN_FNM_HEADER 16384
/// A prepared model: this header (16 KB, so its weights start on a page of iOS's 16 KB pages), the model's protobuf
/// with each initializer's raw_data replaced by its place in the weights (fields 1001 and 1002 of TensorProto), then
/// the weights, each 64-byte aligned.
typedef struct {
    char magic[8];
    uint32_t version, header_size;
    uint64_t proto_off, proto_len, blob_off, blob_len;
    uint64_t source_size;
    uint8_t source_sha256[32];
} nn_fnm_header;

#endif
