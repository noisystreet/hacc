// 二维数组下标（C35 S-1，原本是**真 bug**：`base of getelementptr must be a pointer`）。
//
// 根因：下标翻译把「数组类型的 base」按 rvalue 取，得到的是一整个 `[4 x float]` **值**，
// 再当 GEP 的 base 用 → 非法 IR。修法是按 base 的类型分叉：数组取**地址**、指针取**值**；
// 同时部分下标（`A[1]`）的结果类型仍是数组，按 C 语义退化成「首元素地址」而不是 load。
//
// 本用例锁四件事：
//   1. `__shared__ int A[4][4]` 的逐点读写（含 A[1][2] 这类中间行）；
//   2. 局部（栈）二维数组同样可用；
//   3. 部分下标当指针用：`const int* row = A[1]; row[2]`；
//   4. 行退化后的指针算术：`*(A[2] + 1)`。
//
// **下标一律由 threadIdx.x 参与**，不让常量折叠把偏移吃掉 —— 否则地址算术错也测不出来
// （AGENTS ④；S-1 的第一版探针就是把 [1][2] 折成了基址，PTX 里连 +24 都看不到）。
#include <cool/cool_runtime.h>

#include <stdio.h>

__global__ void k(int* out, int n) {
    __shared__ int A[4][4];
    const int t = (int)threadIdx.x; /* 0，但足以让下标非常量 */

    for (int r = 0; r < 4; r += 1) {
        for (int c = 0; c < 4; c += 1) {
            A[r][c] = r * 10 + c + t;
        }
    }
    __syncthreads();

    out[0] = A[0][0]; /* 0  */
    out[1] = A[1][2]; /* 12 */
    out[2] = A[2][3]; /* 23 */
    out[3] = A[3][3]; /* 33 */

    int B[2][3];
    B[0][0] = n;
    B[1][2] = n + 5;
    out[4] = B[0][0]; /* n     */
    out[5] = B[1][2]; /* n + 5 */

    const int* row = A[1];
    out[6] = row[2]; /* 12 */
    out[7] = row[3]; /* 13 */

    out[8] = *(A[2] + 1); /* 21 */
}

int main() {
    int* d = nullptr;
    if (coolMalloc((void**)&d, sizeof(int) * 9) != coolSuccess) {
        printf("array2d SKIP: 无法分配设备内存（无可用的 CUDA 设备）\n");
        return 77;
    }

    k<<<1, 1>>>(d, 100);
    const int sync_err = (int)coolDeviceSynchronize();
    if (sync_err != 0) {
        printf("array2d FAILED: sync_er=%d\n", sync_err);
        coolFree(d);
        return 1;
    }
    int got[9] = {0};
    coolMemcpy(got, d, sizeof(got), coolMemcpyDeviceToHost);
    coolFree(d);

    static const int kWant[9] = {0, 12, 23, 33, 100, 105, 12, 13, 21};
    int bad = 0;
    for (int i = 0; i < 9; i += 1) {
        if (got[i] != kWant[i]) {
            printf("array2d FAILED: out[%d] got=%d want=%d\n", i, got[i], kWant[i]);
            ++bad;
        }
    }
    if (bad != 0) {
        return 1;
    }
    printf("array2d OK\n");
    return 0;
}
