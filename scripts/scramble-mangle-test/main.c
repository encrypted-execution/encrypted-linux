/* main.c — references an exported function and an exported variable. */
extern int compute(int x);
extern int shared_counter;

int main(void) {
    return compute(21) + shared_counter - 20;
}
