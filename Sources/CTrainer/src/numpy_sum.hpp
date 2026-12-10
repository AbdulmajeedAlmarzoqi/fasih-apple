// numpy's order of floating-point sums, where the original trainer's results depend on it.
// A sum along a contiguous axis (np.sum of a row, x.mean(1)) is numpy's pairwise sum: eight running sums for up to
// 128 values, halves above that. A sum down the rows (x.sum(0)) adds each row in turn.
#ifndef CTRAINER_NUMPY_SUM_HPP
#define CTRAINER_NUMPY_SUM_HPP

#include <cstddef>

namespace ctr {

template <class T>
T pairwise_sum(const T *a, std::ptrdiff_t n, std::ptrdiff_t stride = 1) {
    if (n < 8) {
        T res = 0;
        for (std::ptrdiff_t i = 0; i < n; i++) res += a[i * stride];
        return res;
    }
    if (n <= 128) {
        T r[8];
        for (int j = 0; j < 8; j++) r[j] = a[j * stride];
        std::ptrdiff_t i;
        for (i = 8; i < n - (n % 8); i += 8)
            for (int j = 0; j < 8; j++) r[j] += a[(i + j) * stride];
        T res = ((r[0] + r[1]) + (r[2] + r[3])) + ((r[4] + r[5]) + (r[6] + r[7]));
        for (; i < n; i++) res += a[i * stride];
        return res;
    }
    std::ptrdiff_t n2 = n / 2;
    n2 -= n2 % 8;
    return pairwise_sum(a, n2, stride) + pairwise_sum(a + n2 * stride, n - n2, stride);
}

}  // namespace ctr

#endif
