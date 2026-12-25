#include <stdio.h>
#include <stdlib.h>
#include "../Sources/JBSPlatform.h"
int main(void) {
    unsigned checks=0;
    for (long a=-1;a<=30;a++) for (long b=-1;b<=25;b++) for (long c=-1;c<=30;c++) {
        int expected=(a>=15 && a<=17 && b>=0 && c>=0 && (a<17 || b<3 || (b==3 && c<=1)));
        if (JBSOSAllowed(a,b,c)!=expected) return 1;
        checks++;
    }
    printf("{\"platform_checks\":%u,\"success\":true}\n",checks);
    return 0;
}
