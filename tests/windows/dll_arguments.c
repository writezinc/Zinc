__declspec(dllexport) int weighted(int a, int b, int c, int d, int e, int f, int g, int h) {
    return a + 2*b + 3*c + 4*d + 5*e + 6*f + 7*g + 8*h;
}

__declspec(dllexport) double mixed(double a, int b, double c, double d, double e, int f, double g, double h) {
    return a + 2*b + 3*c + 4*d + 5*e + 6*f + 7*g + 8*h;
}
__declspec(dllexport) int second(int a, double b, int c, double d) {
    return a + (int)(b * 2) + c + (int)(d * 4);
}
