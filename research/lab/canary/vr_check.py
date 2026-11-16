from math import sqrt
def clip(x,a,b): return max(a,min(b,x))
def old(L,sa,sb,R):           # formula in the locked doc
    s=clip(sqrt(R),sa,sb); return L*(2*s-sa-s*s/sb)
def new(L,sa,sb,R):           # corrected: value = x*R + y at clipped sqrt price
    s=clip(sqrt(R),sa,sb); return L*((1/s-1/sb)*R+(s-sa))
def truth(L,sa,sb,P):         # holdings at price P (v3/v4 position maths) valued at P
    s=clip(sqrt(P),sa,sb); x=L*(1/s-1/sb); y=L*(s-sa); return x*P+y
sa,sb=sqrt(2700),sqrt(3300)
print("R     truth       old formula   corrected")
for R in (2000,2600,2700,3000,3300,3600):
    print(R, round(truth(1,sa,sb,R),6), round(old(1,sa,sb,R),6), round(new(1,sa,sb,R),6))
