/* libthing.c — exported function and data parity fixtures. */
int shared_counter = 20;
int compute(int x) {
    return x + x + shared_counter - 20;
}
