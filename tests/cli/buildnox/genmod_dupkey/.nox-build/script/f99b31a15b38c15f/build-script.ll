@fmt_int = private unnamed_addr global [6 x i8] c"%lld\0A\00"
@fmt_float = private unnamed_addr global [4 x i8] c"%g\0A\00"
@fmt_str = private unnamed_addr global [4 x i8] c"%s\0A\00"
@fmt_bool_true = private unnamed_addr global [6 x i8] c"True\0A\00"
@fmt_bool_false = private unnamed_addr global [7 x i8] c"False\0A\00"
@fmt_newline = private unnamed_addr global [2 x i8] c"\0A\00"
@fmt_int_frag = private unnamed_addr global [5 x i8] c"%lld\00"
@fmt_float_frag = private unnamed_addr global [3 x i8] c"%g\00"
@fmt_str_frag = private unnamed_addr global [5 x i8] c"'%s'\00"
@fmt_bool_true_frag = private unnamed_addr global [5 x i8] c"True\00"
@fmt_bool_false_frag = private unnamed_addr global [6 x i8] c"False\00"
@fmt_lbracket = private unnamed_addr global [2 x i8] c"[\00"
@fmt_rbracket = private unnamed_addr global [2 x i8] c"]\00"
@fmt_rparen = private unnamed_addr global [2 x i8] c")\00"
@fmt_comma_sp = private unnamed_addr global [3 x i8] c", \00"
@fmt_uint = private unnamed_addr global [6 x i8] c"%llu\0A\00"
@fmt_uint_frag = private unnamed_addr global [5 x i8] c"%llu\00"
@nox_ascii_chars = external global [3072 x i8]
define void @Exception___init__(i64 %rt, i64 %p_self, i64 %p_message) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_message, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = load i64, ptr %t3
    %t7 = icmp eq i64 %t5, 0
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %retain_skip1, label %retain0
retain0:
    %t9 = sub i64 %t5, 16
    %t11 = inttoptr i64 %t9 to ptr
    %t10 = load atomic i64, ptr %t11 monotonic, align 8
    %t13 = icmp sge i64 %t10, 536870912
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %retain_done2, label %retain_bump3
retain_bump3:
    %t15 = inttoptr i64 %t9 to ptr
    %t16 = load i64, ptr %t15, align 8
    %t17 = add i64 %t16, 1
    store i64 %t17, ptr %t15, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t18 = add i64 %t4, 16
    %t20 = inttoptr i64 %t18 to ptr
    %t19 = load i64, ptr %t20
    %t21 = inttoptr i64 %t18 to ptr
    store i64 %t5, ptr %t21
    %t23 = icmp eq i64 %t19, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip5, label %release4
release4:
    %t25 = sub i64 %t19, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done9, label %str_rel_atomic10
str_rel_atomic10:
    %t31 = sub i64 %t19, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free7, label %str_free_skip8
str_free7:
    call void @nox_str_free_now(i64 %rt, i64 %t19)
    br label %str_free_done9
str_free_skip8:
    br label %str_free_done9
str_free_done9:
    br label %release_done6
release_skip5:
    br label %release_done6
release_done6:
    %t38 = load i64, ptr %t1
    %t39 = add i64 %t38, 24
    %t40 = inttoptr i64 %t39 to ptr
    store i64 0, ptr %t40
    %t41 = load i64, ptr %t1
    %t42 = add i64 ptrtoint (ptr @str0 to i64), 16
    %t43 = add i64 %t41, 32
    %t45 = inttoptr i64 %t43 to ptr
    %t44 = load i64, ptr %t45
    %t46 = inttoptr i64 %t43 to ptr
    store i64 %t42, ptr %t46
    %t48 = icmp eq i64 %t44, 0
    %t47 = zext i1 %t48 to i32
    %t49 = icmp ne i32 %t47, 0
    br i1 %t49, label %release_skip12, label %release11
release11:
    %t50 = sub i64 %t44, 16
    %t52 = inttoptr i64 %t50 to ptr
    %t51 = load atomic i64, ptr %t52 monotonic, align 8
    %t54 = icmp sge i64 %t51, 536870912
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %str_free_done16, label %str_rel_atomic17
str_rel_atomic17:
    %t56 = sub i64 %t44, 16
    %t57 = inttoptr i64 %t56 to ptr
    %t58 = load i64, ptr %t57, align 8
    %t59 = sub i64 %t58, 1
    store i64 %t59, ptr %t57, align 8
    %t61 = icmp sle i64 %t59, 0
    %t60 = zext i1 %t61 to i32
    %t62 = icmp ne i32 %t60, 0
    br i1 %t62, label %str_free14, label %str_free_skip15
str_free14:
    call void @nox_str_free_now(i64 %rt, i64 %t44)
    br label %str_free_done16
str_free_skip15:
    br label %str_free_done16
str_free_done16:
    br label %release_done13
release_skip12:
    br label %release_done13
release_done13:
    br label %fn_end18
fn_end18:
    ret void
}
define i64 @Exception___str__(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = add i64 %t2, 16
    %t5 = inttoptr i64 %t3 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t4, 0
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %retain_skip1, label %retain0
retain0:
    %t9 = sub i64 %t4, 16
    %t11 = inttoptr i64 %t9 to ptr
    %t10 = load atomic i64, ptr %t11 monotonic, align 8
    %t13 = icmp sge i64 %t10, 536870912
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %retain_done2, label %retain_bump3
retain_bump3:
    %t15 = inttoptr i64 %t9 to ptr
    %t16 = load i64, ptr %t15, align 8
    %t17 = add i64 %t16, 1
    store i64 %t17, ptr %t15, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    ret i64 %t4
after_return4:
    br label %fn_end5
fn_end5:
    ret i64 0
}
define void @Exception_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @Exception_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @Exception_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @Exception_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@Exception_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @ValueError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @ValueError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @ValueError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @ValueError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@ValueError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @IndexError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @IndexError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @IndexError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @IndexError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@IndexError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @RuntimeError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @RuntimeError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @RuntimeError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @RuntimeError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@RuntimeError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @AssertionError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @AssertionError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @AssertionError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @AssertionError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@AssertionError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @ZeroDivisionError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @ZeroDivisionError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @ZeroDivisionError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @ZeroDivisionError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@ZeroDivisionError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @KeyError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @KeyError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @KeyError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @KeyError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@KeyError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @StopIteration_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @StopIteration_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @StopIteration_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @StopIteration_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@StopIteration_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @GeneratorExit_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @GeneratorExit_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @GeneratorExit_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @GeneratorExit_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@GeneratorExit_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @CancelledError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @CancelledError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @CancelledError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @CancelledError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@CancelledError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @JsonValue___init__(i64 %rt, i64 %p_self, i64 %p_kind, i32 %p_b, double %p_n, i64 %p_s, i64 %p_arr, i64 %p_keys, i64 %p_vals) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [4 x i8], align 4
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    %t15 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_kind, ptr %t3
    store i32 %p_b, ptr %t5
    store double %p_n, ptr %t7
    store i64 %p_s, ptr %t9
    store i64 %p_arr, ptr %t11
    store i64 %p_keys, ptr %t13
    store i64 %p_vals, ptr %t15
    %t16 = load i64, ptr %t1
    %t17 = load i64, ptr %t3
    %t18 = add i64 %t16, 8
    %t19 = inttoptr i64 %t18 to ptr
    store i64 %t17, ptr %t19
    %t20 = load i64, ptr %t1
    %t21 = load i32, ptr %t5
    %t22 = add i64 %t20, 16
    %t23 = inttoptr i64 %t22 to ptr
    store i32 %t21, ptr %t23
    %t24 = load i64, ptr %t1
    %t25 = load double, ptr %t7
    %t26 = add i64 %t24, 24
    %t27 = inttoptr i64 %t26 to ptr
    store double %t25, ptr %t27
    %t28 = load i64, ptr %t1
    %t29 = load i64, ptr %t9
    %t31 = icmp eq i64 %t29, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %retain_skip1, label %retain0
retain0:
    %t33 = sub i64 %t29, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %retain_done2, label %retain_bump3
retain_bump3:
    %t39 = inttoptr i64 %t33 to ptr
    %t40 = load i64, ptr %t39, align 8
    %t41 = add i64 %t40, 1
    store i64 %t41, ptr %t39, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t42 = add i64 %t28, 32
    %t44 = inttoptr i64 %t42 to ptr
    %t43 = load i64, ptr %t44
    %t45 = inttoptr i64 %t42 to ptr
    store i64 %t29, ptr %t45
    %t47 = icmp eq i64 %t43, 0
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %release_skip5, label %release4
release4:
    %t49 = sub i64 %t43, 16
    %t51 = inttoptr i64 %t49 to ptr
    %t50 = load atomic i64, ptr %t51 monotonic, align 8
    %t53 = icmp sge i64 %t50, 536870912
    %t52 = zext i1 %t53 to i32
    %t54 = icmp ne i32 %t52, 0
    br i1 %t54, label %str_free_done9, label %str_rel_atomic10
str_rel_atomic10:
    %t55 = sub i64 %t43, 16
    %t56 = inttoptr i64 %t55 to ptr
    %t57 = load i64, ptr %t56, align 8
    %t58 = sub i64 %t57, 1
    store i64 %t58, ptr %t56, align 8
    %t60 = icmp sle i64 %t58, 0
    %t59 = zext i1 %t60 to i32
    %t61 = icmp ne i32 %t59, 0
    br i1 %t61, label %str_free7, label %str_free_skip8
str_free7:
    call void @nox_str_free_now(i64 %rt, i64 %t43)
    br label %str_free_done9
str_free_skip8:
    br label %str_free_done9
str_free_done9:
    br label %release_done6
release_skip5:
    br label %release_done6
release_done6:
    %t62 = load i64, ptr %t1
    %t63 = load i64, ptr %t11
    %t65 = icmp eq i64 %t63, 0
    %t64 = zext i1 %t65 to i32
    %t66 = icmp ne i32 %t64, 0
    br i1 %t66, label %retain_skip12, label %retain11
retain11:
    %t67 = sub i64 %t63, 8
    %t68 = inttoptr i64 %t67 to ptr
    %t69 = load i64, ptr %t68, align 8
    %t70 = add i64 %t69, 1
    store i64 %t70, ptr %t68, align 8
    br label %retain_done13
retain_skip12:
    br label %retain_done13
retain_done13:
    %t71 = add i64 %t62, 40
    %t73 = inttoptr i64 %t71 to ptr
    %t72 = load i64, ptr %t73
    %t74 = inttoptr i64 %t71 to ptr
    store i64 %t63, ptr %t74
    %t76 = icmp eq i64 %t72, 0
    %t75 = zext i1 %t76 to i32
    %t77 = icmp ne i32 %t75, 0
    br i1 %t77, label %release_skip15, label %release14
release14:
    call void @List_JsonValue_release(i64 %rt, i64 %t72)
    br label %release_done16
release_skip15:
    br label %release_done16
release_done16:
    %t78 = load i64, ptr %t1
    %t79 = load i64, ptr %t13
    %t81 = icmp eq i64 %t79, 0
    %t80 = zext i1 %t81 to i32
    %t82 = icmp ne i32 %t80, 0
    br i1 %t82, label %retain_skip18, label %retain17
retain17:
    %t83 = sub i64 %t79, 8
    %t84 = inttoptr i64 %t83 to ptr
    %t85 = load i64, ptr %t84, align 8
    %t86 = add i64 %t85, 1
    store i64 %t86, ptr %t84, align 8
    br label %retain_done19
retain_skip18:
    br label %retain_done19
retain_done19:
    %t87 = add i64 %t78, 48
    %t89 = inttoptr i64 %t87 to ptr
    %t88 = load i64, ptr %t89
    %t90 = inttoptr i64 %t87 to ptr
    store i64 %t79, ptr %t90
    %t92 = icmp eq i64 %t88, 0
    %t91 = zext i1 %t92 to i32
    %t93 = icmp ne i32 %t91, 0
    br i1 %t93, label %release_skip21, label %release20
release20:
    call void @List_str_release(i64 %rt, i64 %t88)
    br label %release_done22
release_skip21:
    br label %release_done22
release_done22:
    %t94 = load i64, ptr %t1
    %t95 = load i64, ptr %t15
    %t97 = icmp eq i64 %t95, 0
    %t96 = zext i1 %t97 to i32
    %t98 = icmp ne i32 %t96, 0
    br i1 %t98, label %retain_skip24, label %retain23
retain23:
    %t99 = sub i64 %t95, 8
    %t100 = inttoptr i64 %t99 to ptr
    %t101 = load i64, ptr %t100, align 8
    %t102 = add i64 %t101, 1
    store i64 %t102, ptr %t100, align 8
    br label %retain_done25
retain_skip24:
    br label %retain_done25
retain_done25:
    %t103 = add i64 %t94, 56
    %t105 = inttoptr i64 %t103 to ptr
    %t104 = load i64, ptr %t105
    %t106 = inttoptr i64 %t103 to ptr
    store i64 %t95, ptr %t106
    %t108 = icmp eq i64 %t104, 0
    %t107 = zext i1 %t108 to i32
    %t109 = icmp ne i32 %t107, 0
    br i1 %t109, label %release_skip27, label %release26
release26:
    call void @List_JsonValue_release(i64 %rt, i64 %t104)
    br label %release_done28
release_skip27:
    br label %release_done28
release_done28:
    %t110 = load i64, ptr %t1
    %t111 = load i64, ptr %t9
    %t113 = icmp eq i64 %t111, 0
    %t112 = zext i1 %t113 to i32
    %t114 = icmp ne i32 %t112, 0
    br i1 %t114, label %retain_skip30, label %retain29
retain29:
    %t115 = sub i64 %t111, 16
    %t117 = inttoptr i64 %t115 to ptr
    %t116 = load atomic i64, ptr %t117 monotonic, align 8
    %t119 = icmp sge i64 %t116, 536870912
    %t118 = zext i1 %t119 to i32
    %t120 = icmp ne i32 %t118, 0
    br i1 %t120, label %retain_done31, label %retain_bump32
retain_bump32:
    %t121 = inttoptr i64 %t115 to ptr
    %t122 = load i64, ptr %t121, align 8
    %t123 = add i64 %t122, 1
    store i64 %t123, ptr %t121, align 8
    br label %retain_done31
retain_skip30:
    br label %retain_done31
retain_done31:
    %t124 = add i64 %t110, 64
    %t126 = inttoptr i64 %t124 to ptr
    %t125 = load i64, ptr %t126
    %t127 = inttoptr i64 %t124 to ptr
    store i64 %t111, ptr %t127
    %t129 = icmp eq i64 %t125, 0
    %t128 = zext i1 %t129 to i32
    %t130 = icmp ne i32 %t128, 0
    br i1 %t130, label %release_skip34, label %release33
release33:
    %t131 = sub i64 %t125, 16
    %t133 = inttoptr i64 %t131 to ptr
    %t132 = load atomic i64, ptr %t133 monotonic, align 8
    %t135 = icmp sge i64 %t132, 536870912
    %t134 = zext i1 %t135 to i32
    %t136 = icmp ne i32 %t134, 0
    br i1 %t136, label %str_free_done38, label %str_rel_atomic39
str_rel_atomic39:
    %t137 = sub i64 %t125, 16
    %t138 = inttoptr i64 %t137 to ptr
    %t139 = load i64, ptr %t138, align 8
    %t140 = sub i64 %t139, 1
    store i64 %t140, ptr %t138, align 8
    %t142 = icmp sle i64 %t140, 0
    %t141 = zext i1 %t142 to i32
    %t143 = icmp ne i32 %t141, 0
    br i1 %t143, label %str_free36, label %str_free_skip37
str_free36:
    call void @nox_str_free_now(i64 %rt, i64 %t125)
    br label %str_free_done38
str_free_skip37:
    br label %str_free_done38
str_free_done38:
    br label %release_done35
release_skip34:
    br label %release_done35
release_done35:
    %t144 = load i64, ptr %t1
    %t145 = add i64 %t144, 72
    %t146 = inttoptr i64 %t145 to ptr
    store i64 0, ptr %t146
    br label %fn_end40
fn_end40:
    ret void
}
define void @JsonValue_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_possible_root2
release_possible_root2:
    call void @nox_cycle_possible_root(i64 %rt, i64 %p)
    br label %release_done1
release_free0:
    call void @nox_cycle_forget(i64 %rt, i64 %p)
    %t8 = add i64 %p, 32
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip4, label %release3
release3:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done8, label %str_rel_atomic9
str_rel_atomic9:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free6, label %str_free_skip7
str_free6:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done8
str_free_skip7:
    br label %str_free_done8
str_free_done8:
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    %t27 = add i64 %p, 40
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip11, label %release10
release10:
    call void @List_JsonValue_release(i64 %rt, i64 %t28)
    br label %release_done12
release_skip11:
    br label %release_done12
release_done12:
    %t33 = add i64 %p, 48
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load i64, ptr %t35
    %t37 = icmp eq i64 %t34, 0
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %release_skip14, label %release13
release13:
    call void @List_str_release(i64 %rt, i64 %t34)
    br label %release_done15
release_skip14:
    br label %release_done15
release_done15:
    %t39 = add i64 %p, 56
    %t41 = inttoptr i64 %t39 to ptr
    %t40 = load i64, ptr %t41
    %t43 = icmp eq i64 %t40, 0
    %t42 = zext i1 %t43 to i32
    %t44 = icmp ne i32 %t42, 0
    br i1 %t44, label %release_skip17, label %release16
release16:
    call void @List_JsonValue_release(i64 %rt, i64 %t40)
    br label %release_done18
release_skip17:
    br label %release_done18
release_done18:
    %t45 = add i64 %p, 64
    %t47 = inttoptr i64 %t45 to ptr
    %t46 = load i64, ptr %t47
    %t49 = icmp eq i64 %t46, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %release_skip20, label %release19
release19:
    %t51 = sub i64 %t46, 16
    %t53 = inttoptr i64 %t51 to ptr
    %t52 = load atomic i64, ptr %t53 monotonic, align 8
    %t55 = icmp sge i64 %t52, 536870912
    %t54 = zext i1 %t55 to i32
    %t56 = icmp ne i32 %t54, 0
    br i1 %t56, label %str_free_done24, label %str_rel_atomic25
str_rel_atomic25:
    %t57 = sub i64 %t46, 16
    %t58 = inttoptr i64 %t57 to ptr
    %t59 = load i64, ptr %t58, align 8
    %t60 = sub i64 %t59, 1
    store i64 %t60, ptr %t58, align 8
    %t62 = icmp sle i64 %t60, 0
    %t61 = zext i1 %t62 to i32
    %t63 = icmp ne i32 %t61, 0
    br i1 %t63, label %str_free22, label %str_free_skip23
str_free22:
    call void @nox_str_free_now(i64 %rt, i64 %t46)
    br label %str_free_done24
str_free_skip23:
    br label %str_free_done24
str_free_done24:
    br label %release_done21
release_skip20:
    br label %release_done21
release_done21:
    %t64 = sub i64 %rt, 24
    %t66 = inttoptr i64 %t64 to ptr
    %t65 = load i64, ptr %t66
    %t68 = icmp eq i64 %t65, 0
    %t67 = zext i1 %t68 to i32
    %t69 = icmp ne i32 %t67, 0
    br i1 %t69, label %cfree_slow26, label %cfree_fast27
cfree_fast27:
    %t70 = sub i64 %rt, 32
    %t72 = inttoptr i64 %t70 to ptr
    %t71 = load i64, ptr %t72
    %t73 = add i64 %t71, 24
    %t75 = inttoptr i64 %t73 to ptr
    %t74 = load i64, ptr %t75
    %t76 = sub i64 %p, 8
    %t77 = inttoptr i64 %t76 to ptr
    store i64 %t74, ptr %t77
    %t78 = inttoptr i64 %t73 to ptr
    store i64 %t76, ptr %t78
    br label %cfree_done28
cfree_slow26:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 80)
    br label %cfree_done28
cfree_done28:
    br label %release_done1
release_done1:
    ret void
}
define i32 @JsonValue_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 8
    %t1 = add i64 %b, 8
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, %t4
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %eqcmp_cont1, label %classeq_mismatch0
eqcmp_cont1:
    %t9 = add i64 %a, 16
    %t10 = add i64 %b, 16
    %t12 = inttoptr i64 %t9 to ptr
    %t11 = load i32, ptr %t12
    %t14 = inttoptr i64 %t10 to ptr
    %t13 = load i32, ptr %t14
    %t16 = icmp eq i32 %t11, %t13
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %eqcmp_cont2, label %classeq_mismatch0
eqcmp_cont2:
    %t18 = add i64 %a, 24
    %t19 = add i64 %b, 24
    %t21 = inttoptr i64 %t18 to ptr
    %t20 = load double, ptr %t21
    %t23 = inttoptr i64 %t19 to ptr
    %t22 = load double, ptr %t23
    %t25 = fcmp oeq double %t20, %t22
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t27 = add i64 %a, 32
    %t28 = add i64 %b, 32
    %t30 = inttoptr i64 %t27 to ptr
    %t29 = load i64, ptr %t30
    %t32 = inttoptr i64 %t28 to ptr
    %t31 = load i64, ptr %t32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t36 = icmp eq i64 %t31, 0
    %t35 = zext i1 %t36 to i32
    %t37 = or i32 %t33, %t35
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_nullcase4, label %eqcmp_rec5
eqcmp_nullcase4:
    %t39 = and i32 %t33, %t35
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont6, label %classeq_mismatch0
eqcmp_rec5:
    %t41 = call i32 @nox_str_eq(i64 %t29, i64 %t31)
    %t42 = icmp ne i32 %t41, 0
    br i1 %t42, label %eqcmp_cont6, label %classeq_mismatch0
eqcmp_cont6:
    %t43 = add i64 %a, 40
    %t44 = add i64 %b, 40
    %t46 = inttoptr i64 %t43 to ptr
    %t45 = load i64, ptr %t46
    %t48 = inttoptr i64 %t44 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t45, 0
    %t49 = zext i1 %t50 to i32
    %t52 = icmp eq i64 %t47, 0
    %t51 = zext i1 %t52 to i32
    %t53 = or i32 %t49, %t51
    %t54 = icmp ne i32 %t53, 0
    br i1 %t54, label %eqcmp_nullcase7, label %eqcmp_rec8
eqcmp_nullcase7:
    %t55 = and i32 %t49, %t51
    %t56 = icmp ne i32 %t55, 0
    br i1 %t56, label %eqcmp_cont9, label %classeq_mismatch0
eqcmp_rec8:
    %t57 = call i32 @List_JsonValue_eq(i64 %rt, i64 %t45, i64 %t47)
    %t58 = icmp ne i32 %t57, 0
    br i1 %t58, label %eqcmp_cont9, label %classeq_mismatch0
eqcmp_cont9:
    %t59 = add i64 %a, 48
    %t60 = add i64 %b, 48
    %t62 = inttoptr i64 %t59 to ptr
    %t61 = load i64, ptr %t62
    %t64 = inttoptr i64 %t60 to ptr
    %t63 = load i64, ptr %t64
    %t66 = icmp eq i64 %t61, 0
    %t65 = zext i1 %t66 to i32
    %t68 = icmp eq i64 %t63, 0
    %t67 = zext i1 %t68 to i32
    %t69 = or i32 %t65, %t67
    %t70 = icmp ne i32 %t69, 0
    br i1 %t70, label %eqcmp_nullcase10, label %eqcmp_rec11
eqcmp_nullcase10:
    %t71 = and i32 %t65, %t67
    %t72 = icmp ne i32 %t71, 0
    br i1 %t72, label %eqcmp_cont12, label %classeq_mismatch0
eqcmp_rec11:
    %t73 = call i32 @List_str_eq(i64 %rt, i64 %t61, i64 %t63)
    %t74 = icmp ne i32 %t73, 0
    br i1 %t74, label %eqcmp_cont12, label %classeq_mismatch0
eqcmp_cont12:
    %t75 = add i64 %a, 56
    %t76 = add i64 %b, 56
    %t78 = inttoptr i64 %t75 to ptr
    %t77 = load i64, ptr %t78
    %t80 = inttoptr i64 %t76 to ptr
    %t79 = load i64, ptr %t80
    %t82 = icmp eq i64 %t77, 0
    %t81 = zext i1 %t82 to i32
    %t84 = icmp eq i64 %t79, 0
    %t83 = zext i1 %t84 to i32
    %t85 = or i32 %t81, %t83
    %t86 = icmp ne i32 %t85, 0
    br i1 %t86, label %eqcmp_nullcase13, label %eqcmp_rec14
eqcmp_nullcase13:
    %t87 = and i32 %t81, %t83
    %t88 = icmp ne i32 %t87, 0
    br i1 %t88, label %eqcmp_cont15, label %classeq_mismatch0
eqcmp_rec14:
    %t89 = call i32 @List_JsonValue_eq(i64 %rt, i64 %t77, i64 %t79)
    %t90 = icmp ne i32 %t89, 0
    br i1 %t90, label %eqcmp_cont15, label %classeq_mismatch0
eqcmp_cont15:
    %t91 = add i64 %a, 64
    %t92 = add i64 %b, 64
    %t94 = inttoptr i64 %t91 to ptr
    %t93 = load i64, ptr %t94
    %t96 = inttoptr i64 %t92 to ptr
    %t95 = load i64, ptr %t96
    %t98 = icmp eq i64 %t93, 0
    %t97 = zext i1 %t98 to i32
    %t100 = icmp eq i64 %t95, 0
    %t99 = zext i1 %t100 to i32
    %t101 = or i32 %t97, %t99
    %t102 = icmp ne i32 %t101, 0
    br i1 %t102, label %eqcmp_nullcase16, label %eqcmp_rec17
eqcmp_nullcase16:
    %t103 = and i32 %t97, %t99
    %t104 = icmp ne i32 %t103, 0
    br i1 %t104, label %eqcmp_cont18, label %classeq_mismatch0
eqcmp_rec17:
    %t105 = call i32 @nox_str_eq(i64 %t93, i64 %t95)
    %t106 = icmp ne i32 %t105, 0
    br i1 %t106, label %eqcmp_cont18, label %classeq_mismatch0
eqcmp_cont18:
    %t107 = add i64 %a, 72
    %t108 = add i64 %b, 72
    %t110 = inttoptr i64 %t107 to ptr
    %t109 = load i64, ptr %t110
    %t112 = inttoptr i64 %t108 to ptr
    %t111 = load i64, ptr %t112
    %t114 = icmp eq i64 %t109, %t111
    %t113 = zext i1 %t114 to i32
    %t115 = icmp ne i32 %t113, 0
    br i1 %t115, label %eqcmp_cont19, label %classeq_mismatch0
eqcmp_cont19:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @JsonValue_trace(i64 %rt, i64 %p) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t28 = alloca [8 x i8], align 8
    %t38 = alloca [8 x i8], align 8
    %t66 = alloca [8 x i8], align 8
    store i64 0, ptr %t1
    %t2 = add i64 %p, 40
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t6 = icmp eq i64 %t3, 0
    %t5 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t5, 0
    br i1 %t7, label %trace_list_len_skip0, label %trace_list_len_have1
trace_list_len_have1:
    %t9 = inttoptr i64 %t3 to ptr
    %t8 = load i64, ptr %t9
    %t10 = load i64, ptr %t1
    %t11 = add i64 %t10, %t8
    store i64 %t11, ptr %t1
    br label %trace_list_len_after2
trace_list_len_skip0:
    br label %trace_list_len_after2
trace_list_len_after2:
    %t12 = add i64 %p, 56
    %t14 = inttoptr i64 %t12 to ptr
    %t13 = load i64, ptr %t14
    %t16 = icmp eq i64 %t13, 0
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %trace_list_len_skip3, label %trace_list_len_have4
trace_list_len_have4:
    %t19 = inttoptr i64 %t13 to ptr
    %t18 = load i64, ptr %t19
    %t20 = load i64, ptr %t1
    %t21 = add i64 %t20, %t18
    store i64 %t21, ptr %t1
    br label %trace_list_len_after5
trace_list_len_skip3:
    br label %trace_list_len_after5
trace_list_len_after5:
    %t22 = load i64, ptr %t1
    %t23 = mul i64 %t22, 8
    %t24 = add i64 %t23, 8
    %t25 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 %t24)
    %t26 = inttoptr i64 %t25 to ptr
    store i64 %t22, ptr %t26
    store i64 0, ptr %t28
    %t29 = add i64 %p, 40
    %t31 = inttoptr i64 %t29 to ptr
    %t30 = load i64, ptr %t31
    %t33 = icmp eq i64 %t30, 0
    %t32 = zext i1 %t33 to i32
    %t34 = icmp ne i32 %t32, 0
    br i1 %t34, label %trace_list_fill_skip6, label %trace_list_fill_have7
trace_list_fill_have7:
    %t36 = inttoptr i64 %t30 to ptr
    %t35 = load i64, ptr %t36
    store i64 0, ptr %t38
    br label %trace_list_fill_cond9
trace_list_fill_cond9:
    %t39 = load i64, ptr %t38
    %t41 = icmp slt i64 %t39, %t35
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %trace_list_fill_body10, label %trace_list_fill_loopend11
trace_list_fill_body10:
    %t43 = mul i64 %t39, 8
    %t44 = add i64 %t30, 16
    %t46 = inttoptr i64 %t44 to ptr
    %t45 = load i64, ptr %t46, !tbaa !6
    %t47 = add i64 %t45, %t43
    %t49 = inttoptr i64 %t47 to ptr
    %t48 = load i64, ptr %t49
    %t50 = load i64, ptr %t28
    %t51 = mul i64 %t50, 8
    %t52 = add i64 %t51, 8
    %t53 = add i64 %t25, %t52
    %t54 = inttoptr i64 %t53 to ptr
    store i64 %t48, ptr %t54
    %t55 = add i64 %t50, 1
    store i64 %t55, ptr %t28
    %t56 = add i64 %t39, 1
    store i64 %t56, ptr %t38
    br label %trace_list_fill_cond9
trace_list_fill_loopend11:
    br label %trace_list_fill_after8
trace_list_fill_skip6:
    br label %trace_list_fill_after8
trace_list_fill_after8:
    %t57 = add i64 %p, 56
    %t59 = inttoptr i64 %t57 to ptr
    %t58 = load i64, ptr %t59
    %t61 = icmp eq i64 %t58, 0
    %t60 = zext i1 %t61 to i32
    %t62 = icmp ne i32 %t60, 0
    br i1 %t62, label %trace_list_fill_skip12, label %trace_list_fill_have13
trace_list_fill_have13:
    %t64 = inttoptr i64 %t58 to ptr
    %t63 = load i64, ptr %t64
    store i64 0, ptr %t66
    br label %trace_list_fill_cond15
trace_list_fill_cond15:
    %t67 = load i64, ptr %t66
    %t69 = icmp slt i64 %t67, %t63
    %t68 = zext i1 %t69 to i32
    %t70 = icmp ne i32 %t68, 0
    br i1 %t70, label %trace_list_fill_body16, label %trace_list_fill_loopend17
trace_list_fill_body16:
    %t71 = mul i64 %t67, 8
    %t72 = add i64 %t58, 16
    %t74 = inttoptr i64 %t72 to ptr
    %t73 = load i64, ptr %t74, !tbaa !6
    %t75 = add i64 %t73, %t71
    %t77 = inttoptr i64 %t75 to ptr
    %t76 = load i64, ptr %t77
    %t78 = load i64, ptr %t28
    %t79 = mul i64 %t78, 8
    %t80 = add i64 %t79, 8
    %t81 = add i64 %t25, %t80
    %t82 = inttoptr i64 %t81 to ptr
    store i64 %t76, ptr %t82
    %t83 = add i64 %t78, 1
    store i64 %t83, ptr %t28
    %t84 = add i64 %t67, 1
    store i64 %t84, ptr %t66
    br label %trace_list_fill_cond15
trace_list_fill_loopend17:
    br label %trace_list_fill_after14
trace_list_fill_skip12:
    br label %trace_list_fill_after14
trace_list_fill_after14:
    ret i64 %t25
}
define void @JsonValue_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 32
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 40
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %gcfree_list_skip7, label %gcfree_list_have8
gcfree_list_have8:
    call void @nox_list_shallow_gc_free(i64 %rt, i64 %t20)
    br label %gcfree_list_after9
gcfree_list_skip7:
    br label %gcfree_list_after9
gcfree_list_after9:
    %t25 = add i64 %p, 48
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load i64, ptr %t27
    %t29 = icmp eq i64 %t26, 0
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %release_skip11, label %release10
release10:
    call void @List_str_release(i64 %rt, i64 %t26)
    br label %release_done12
release_skip11:
    br label %release_done12
release_done12:
    %t31 = add i64 %p, 56
    %t33 = inttoptr i64 %t31 to ptr
    %t32 = load i64, ptr %t33
    %t35 = icmp eq i64 %t32, 0
    %t34 = zext i1 %t35 to i32
    %t36 = icmp ne i32 %t34, 0
    br i1 %t36, label %gcfree_list_skip13, label %gcfree_list_have14
gcfree_list_have14:
    call void @nox_list_shallow_gc_free(i64 %rt, i64 %t32)
    br label %gcfree_list_after15
gcfree_list_skip13:
    br label %gcfree_list_after15
gcfree_list_after15:
    %t37 = add i64 %p, 64
    %t39 = inttoptr i64 %t37 to ptr
    %t38 = load i64, ptr %t39
    %t41 = icmp eq i64 %t38, 0
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %release_skip17, label %release16
release16:
    %t43 = sub i64 %t38, 16
    %t45 = inttoptr i64 %t43 to ptr
    %t44 = load atomic i64, ptr %t45 monotonic, align 8
    %t47 = icmp sge i64 %t44, 536870912
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %str_free_done21, label %str_rel_atomic22
str_rel_atomic22:
    %t49 = sub i64 %t38, 16
    %t50 = inttoptr i64 %t49 to ptr
    %t51 = load i64, ptr %t50, align 8
    %t52 = sub i64 %t51, 1
    store i64 %t52, ptr %t50, align 8
    %t54 = icmp sle i64 %t52, 0
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %str_free19, label %str_free_skip20
str_free19:
    call void @nox_str_free_now(i64 %rt, i64 %t38)
    br label %str_free_done21
str_free_skip20:
    br label %str_free_done21
str_free_done21:
    br label %release_done18
release_skip17:
    br label %release_done18
release_done18:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 80)
    ret void
}
define void @nox_os_OsError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @nox_os_OsError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @nox_os_OsError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @nox_os_OsError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@nox_os_OsError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @nox_build_BuildError_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 16
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    %t14 = sub i64 %t9, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free_done7, label %str_rel_atomic8
str_rel_atomic8:
    %t20 = sub i64 %t9, 16
    %t21 = inttoptr i64 %t20 to ptr
    %t22 = load i64, ptr %t21, align 8
    %t23 = sub i64 %t22, 1
    store i64 %t23, ptr %t21, align 8
    %t25 = icmp sle i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free5, label %str_free_skip6
str_free5:
    call void @nox_str_free_now(i64 %rt, i64 %t9)
    br label %str_free_done7
str_free_skip6:
    br label %str_free_done7
str_free_done7:
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t27 = add i64 %p, 32
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load i64, ptr %t29
    %t31 = icmp eq i64 %t28, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip10, label %release9
release9:
    %t33 = sub i64 %t28, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t39 = sub i64 %t28, 16
    %t40 = inttoptr i64 %t39 to ptr
    %t41 = load i64, ptr %t40, align 8
    %t42 = sub i64 %t41, 1
    store i64 %t42, ptr %t40, align 8
    %t44 = icmp sle i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t28)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t46 = sub i64 %rt, 24
    %t48 = inttoptr i64 %t46 to ptr
    %t47 = load i64, ptr %t48
    %t50 = icmp eq i64 %t47, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %cfree_slow16, label %cfree_fast17
cfree_fast17:
    %t52 = sub i64 %rt, 32
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = add i64 %t53, 16
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = sub i64 %p, 8
    %t59 = inttoptr i64 %t58 to ptr
    store i64 %t56, ptr %t59
    %t60 = inttoptr i64 %t55 to ptr
    store i64 %t58, ptr %t60
    br label %cfree_done18
cfree_slow16:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    br label %cfree_done18
cfree_done18:
    br label %release_done1
release_done1:
    ret void
}
define i32 @nox_build_BuildError_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 16
    %t1 = add i64 %b, 16
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_str_eq(i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 24
    %t17 = add i64 %b, 24
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 32
    %t26 = add i64 %b, 32
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @nox_build_BuildError_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @nox_build_BuildError_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 16
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = add i64 %p, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip8, label %release7
release7:
    %t25 = sub i64 %t20, 16
    %t27 = inttoptr i64 %t25 to ptr
    %t26 = load atomic i64, ptr %t27 monotonic, align 8
    %t29 = icmp sge i64 %t26, 536870912
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t31 = sub i64 %t20, 16
    %t32 = inttoptr i64 %t31 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = sub i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    %t36 = icmp sle i64 %t34, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t20)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 40)
    ret void
}
@nox_build_BuildError_vtable = private unnamed_addr constant [1 x i64] [i64 ptrtoint (ptr @Exception___str__ to i64)]
define void @nox_build_Build___init__(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    %t15 = alloca [8 x i8], align 8
    %t17 = alloca [8 x i8], align 8
    %t165 = alloca [8 x i8], align 8
    %t212 = alloca [8 x i8], align 8
    %t259 = alloca [8 x i8], align 8
    %t305 = alloca [8 x i8], align 8
    %t373 = alloca [8 x i8], align 8
    store i64 0, ptr %t7
    store i64 0, ptr %t9
    store i64 0, ptr %t17
    store i64 %p_self, ptr %t1
    %t18 = load i64, ptr %t1
    %t19 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    %t20 = inttoptr i64 %t19 to ptr
    store i64 0, ptr %t20
    %t21 = add i64 %t19, 8
    %t22 = inttoptr i64 %t21 to ptr
    store i64 0, ptr %t22
    %t23 = add i64 %t19, 24
    %t24 = add i64 %t19, 16
    %t25 = inttoptr i64 %t24 to ptr
    store i64 %t23, ptr %t25
    %t26 = add i64 %t18, 8
    %t28 = inttoptr i64 %t26 to ptr
    %t27 = load i64, ptr %t28
    %t29 = inttoptr i64 %t26 to ptr
    store i64 %t19, ptr %t29
    %t31 = icmp eq i64 %t27, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip1, label %release0
release0:
    call void @List_str_release(i64 %rt, i64 %t27)
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t33 = load i64, ptr %t1
    %t34 = add i64 %t33, 16
    %t35 = inttoptr i64 %t34 to ptr
    store i64 0, ptr %t35
    %t36 = load i64, ptr %t1
    %t37 = call i64 @nox_dict_new(i64 %rt, i32 1)
    %t38 = add i64 %t36, 24
    %t40 = inttoptr i64 %t38 to ptr
    %t39 = load i64, ptr %t40
    %t41 = inttoptr i64 %t38 to ptr
    store i64 %t37, ptr %t41
    %t43 = icmp eq i64 %t39, 0
    %t42 = zext i1 %t43 to i32
    %t44 = icmp ne i32 %t42, 0
    br i1 %t44, label %release_skip4, label %release3
release3:
    call void @nox_dict_release(i64 %rt, i64 %t39, i32 1, i32 1, i32 0)
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    %t45 = load i64, ptr %t1
    %t46 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    %t47 = inttoptr i64 %t46 to ptr
    store i64 0, ptr %t47
    %t48 = add i64 %t46, 8
    %t49 = inttoptr i64 %t48 to ptr
    store i64 0, ptr %t49
    %t50 = add i64 %t46, 24
    %t51 = add i64 %t46, 16
    %t52 = inttoptr i64 %t51 to ptr
    store i64 %t50, ptr %t52
    %t53 = add i64 %t45, 32
    %t55 = inttoptr i64 %t53 to ptr
    %t54 = load i64, ptr %t55
    %t56 = inttoptr i64 %t53 to ptr
    store i64 %t46, ptr %t56
    %t58 = icmp eq i64 %t54, 0
    %t57 = zext i1 %t58 to i32
    %t59 = icmp ne i32 %t57, 0
    br i1 %t59, label %release_skip7, label %release6
release6:
    call void @List_str_release(i64 %rt, i64 %t54)
    br label %release_done8
release_skip7:
    br label %release_done8
release_done8:
    %t60 = load i64, ptr %t1
    %t61 = add i64 ptrtoint (ptr @str1 to i64), 16
    %t62 = add i64 %t60, 56
    %t64 = inttoptr i64 %t62 to ptr
    %t63 = load i64, ptr %t64
    %t65 = inttoptr i64 %t62 to ptr
    store i64 %t61, ptr %t65
    %t67 = icmp eq i64 %t63, 0
    %t66 = zext i1 %t67 to i32
    %t68 = icmp ne i32 %t66, 0
    br i1 %t68, label %release_skip10, label %release9
release9:
    %t69 = sub i64 %t63, 16
    %t71 = inttoptr i64 %t69 to ptr
    %t70 = load atomic i64, ptr %t71 monotonic, align 8
    %t73 = icmp sge i64 %t70, 536870912
    %t72 = zext i1 %t73 to i32
    %t74 = icmp ne i32 %t72, 0
    br i1 %t74, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t75 = sub i64 %t63, 16
    %t76 = inttoptr i64 %t75 to ptr
    %t77 = load i64, ptr %t76, align 8
    %t78 = sub i64 %t77, 1
    store i64 %t78, ptr %t76, align 8
    %t80 = icmp sle i64 %t78, 0
    %t79 = zext i1 %t80 to i32
    %t81 = icmp ne i32 %t79, 0
    br i1 %t81, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t63)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t82 = load i64, ptr %t1
    %t83 = add i64 ptrtoint (ptr @str2 to i64), 16
    %t84 = add i64 %t82, 64
    %t86 = inttoptr i64 %t84 to ptr
    %t85 = load i64, ptr %t86
    %t87 = inttoptr i64 %t84 to ptr
    store i64 %t83, ptr %t87
    %t89 = icmp eq i64 %t85, 0
    %t88 = zext i1 %t89 to i32
    %t90 = icmp ne i32 %t88, 0
    br i1 %t90, label %release_skip17, label %release16
release16:
    %t91 = sub i64 %t85, 16
    %t93 = inttoptr i64 %t91 to ptr
    %t92 = load atomic i64, ptr %t93 monotonic, align 8
    %t95 = icmp sge i64 %t92, 536870912
    %t94 = zext i1 %t95 to i32
    %t96 = icmp ne i32 %t94, 0
    br i1 %t96, label %str_free_done21, label %str_rel_atomic22
str_rel_atomic22:
    %t97 = sub i64 %t85, 16
    %t98 = inttoptr i64 %t97 to ptr
    %t99 = load i64, ptr %t98, align 8
    %t100 = sub i64 %t99, 1
    store i64 %t100, ptr %t98, align 8
    %t102 = icmp sle i64 %t100, 0
    %t101 = zext i1 %t102 to i32
    %t103 = icmp ne i32 %t101, 0
    br i1 %t103, label %str_free19, label %str_free_skip20
str_free19:
    call void @nox_str_free_now(i64 %rt, i64 %t85)
    br label %str_free_done21
str_free_skip20:
    br label %str_free_done21
str_free_done21:
    br label %release_done18
release_skip17:
    br label %release_done18
release_done18:
    %t104 = load i64, ptr %t1
    %t105 = add i64 ptrtoint (ptr @str3 to i64), 16
    %t106 = add i64 %t104, 72
    %t108 = inttoptr i64 %t106 to ptr
    %t107 = load i64, ptr %t108
    %t109 = inttoptr i64 %t106 to ptr
    store i64 %t105, ptr %t109
    %t111 = icmp eq i64 %t107, 0
    %t110 = zext i1 %t111 to i32
    %t112 = icmp ne i32 %t110, 0
    br i1 %t112, label %release_skip24, label %release23
release23:
    %t113 = sub i64 %t107, 16
    %t115 = inttoptr i64 %t113 to ptr
    %t114 = load atomic i64, ptr %t115 monotonic, align 8
    %t117 = icmp sge i64 %t114, 536870912
    %t116 = zext i1 %t117 to i32
    %t118 = icmp ne i32 %t116, 0
    br i1 %t118, label %str_free_done28, label %str_rel_atomic29
str_rel_atomic29:
    %t119 = sub i64 %t107, 16
    %t120 = inttoptr i64 %t119 to ptr
    %t121 = load i64, ptr %t120, align 8
    %t122 = sub i64 %t121, 1
    store i64 %t122, ptr %t120, align 8
    %t124 = icmp sle i64 %t122, 0
    %t123 = zext i1 %t124 to i32
    %t125 = icmp ne i32 %t123, 0
    br i1 %t125, label %str_free26, label %str_free_skip27
str_free26:
    call void @nox_str_free_now(i64 %rt, i64 %t107)
    br label %str_free_done28
str_free_skip27:
    br label %str_free_done28
str_free_done28:
    br label %release_done25
release_skip24:
    br label %release_done25
release_done25:
    store i64 1, ptr %t3
    %t126 = call i64 @nox_os_arg_count_raw()
    store i64 %t126, ptr %t13
    br label %inline_done30
after_inline_return31:
    br label %inline_done30
inline_done30:
    %t127 = load i64, ptr %t13
    store i64 %t127, ptr %t5
    br label %while_cond32
while_cond32:
    %t128 = load i64, ptr %t3
    %t129 = load i64, ptr %t5
    %t131 = icmp slt i64 %t128, %t129
    %t130 = zext i1 %t131 to i32
    %t132 = icmp ne i32 %t130, 0
    br i1 %t132, label %while_body33, label %while_end34
while_body33:
    %t133 = load i64, ptr %t3
    store i64 %t133, ptr %t15
    %t134 = load i64, ptr %t15
    %t135 = call i64 @nox_os_arg_raw(i64 %rt, i64 %t134)
    store i64 %t135, ptr %t17
    br label %inline_done35
after_inline_return36:
    br label %inline_done35
inline_done35:
    %t136 = load i64, ptr %t17
    %t137 = load i64, ptr %t7
    %t139 = icmp eq i64 %t137, 0
    %t138 = zext i1 %t139 to i32
    %t140 = icmp ne i32 %t138, 0
    br i1 %t140, label %release_skip38, label %release37
release37:
    %t141 = sub i64 %t137, 16
    %t143 = inttoptr i64 %t141 to ptr
    %t142 = load atomic i64, ptr %t143 monotonic, align 8
    %t145 = icmp sge i64 %t142, 536870912
    %t144 = zext i1 %t145 to i32
    %t146 = icmp ne i32 %t144, 0
    br i1 %t146, label %str_free_done42, label %str_rel_atomic43
str_rel_atomic43:
    %t147 = sub i64 %t137, 16
    %t148 = inttoptr i64 %t147 to ptr
    %t149 = load i64, ptr %t148, align 8
    %t150 = sub i64 %t149, 1
    store i64 %t150, ptr %t148, align 8
    %t152 = icmp sle i64 %t150, 0
    %t151 = zext i1 %t152 to i32
    %t153 = icmp ne i32 %t151, 0
    br i1 %t153, label %str_free40, label %str_free_skip41
str_free40:
    call void @nox_str_free_now(i64 %rt, i64 %t137)
    br label %str_free_done42
str_free_skip41:
    br label %str_free_done42
str_free_done42:
    br label %release_done39
release_skip38:
    br label %release_done39
release_done39:
    store i64 0, ptr %t7
    store i64 %t136, ptr %t7
    %t154 = load i64, ptr %t7
    %t155 = add i64 ptrtoint (ptr @str4 to i64), 16
    %t157 = call i64 @nox_strings_starts_with_raw(i64 %t154, i64 %t155)
    %t158 = icmp ne i64 %t157, 0
    %t156 = zext i1 %t158 to i32
    %t159 = icmp ne i32 %t156, 0
    br i1 %t159, label %if_then45, label %if_elif46
if_then45:
    %t160 = load i64, ptr %t1
    %t161 = load i64, ptr %t7
    %t162 = load i64, ptr %t7
    %t167 = icmp eq i64 %t162, 0
    %t166 = zext i1 %t167 to i32
    %t168 = icmp ne i32 %t166, 0
    br i1 %t168, label %strlen_slow49, label %strlen_chk47
strlen_chk47:
    %t169 = sub i64 %t162, 8
    %t171 = inttoptr i64 %t169 to ptr
    %t170 = load i64, ptr %t171
    %t172 = lshr i64 %t170, 61
    %t173 = and i64 %t172, 3
    %t175 = icmp eq i64 %t173, 1
    %t174 = zext i1 %t175 to i32
    %t176 = icmp ne i32 %t174, 0
    br i1 %t176, label %strlen_fast48, label %strlen_slow49
strlen_fast48:
    %t177 = and i64 %t170, 4503599627370495
    store i64 %t177, ptr %t165
    br label %strlen_done50
strlen_slow49:
    %t178 = call i64 @nox_str_char_count(i64 %t162)
    store i64 %t178, ptr %t165
    br label %strlen_done50
strlen_done50:
    %t179 = load i64, ptr %t165
    %t180 = call i64 @nox_str_slice_op(i64 %rt, i64 %t161, i64 11, i32 1, i64 %t179, i32 1, i64 0, i32 0)
    %t181 = add i64 %t160, 56
    %t183 = inttoptr i64 %t181 to ptr
    %t182 = load i64, ptr %t183
    %t184 = inttoptr i64 %t181 to ptr
    store i64 %t180, ptr %t184
    %t186 = icmp eq i64 %t182, 0
    %t185 = zext i1 %t186 to i32
    %t187 = icmp ne i32 %t185, 0
    br i1 %t187, label %release_skip52, label %release51
release51:
    %t188 = sub i64 %t182, 16
    %t190 = inttoptr i64 %t188 to ptr
    %t189 = load atomic i64, ptr %t190 monotonic, align 8
    %t192 = icmp sge i64 %t189, 536870912
    %t191 = zext i1 %t192 to i32
    %t193 = icmp ne i32 %t191, 0
    br i1 %t193, label %str_free_done56, label %str_rel_atomic57
str_rel_atomic57:
    %t194 = sub i64 %t182, 16
    %t195 = inttoptr i64 %t194 to ptr
    %t196 = load i64, ptr %t195, align 8
    %t197 = sub i64 %t196, 1
    store i64 %t197, ptr %t195, align 8
    %t199 = icmp sle i64 %t197, 0
    %t198 = zext i1 %t199 to i32
    %t200 = icmp ne i32 %t198, 0
    br i1 %t200, label %str_free54, label %str_free_skip55
str_free54:
    call void @nox_str_free_now(i64 %rt, i64 %t182)
    br label %str_free_done56
str_free_skip55:
    br label %str_free_done56
str_free_done56:
    br label %release_done53
release_skip52:
    br label %release_done53
release_done53:
    br label %if_end44
if_elif46:
    %t201 = load i64, ptr %t7
    %t202 = add i64 ptrtoint (ptr @str5 to i64), 16
    %t204 = call i64 @nox_strings_starts_with_raw(i64 %t201, i64 %t202)
    %t205 = icmp ne i64 %t204, 0
    %t203 = zext i1 %t205 to i32
    %t206 = icmp ne i32 %t203, 0
    br i1 %t206, label %if_elif_body58, label %if_elif59
if_elif_body58:
    %t207 = load i64, ptr %t1
    %t208 = load i64, ptr %t7
    %t209 = load i64, ptr %t7
    %t214 = icmp eq i64 %t209, 0
    %t213 = zext i1 %t214 to i32
    %t215 = icmp ne i32 %t213, 0
    br i1 %t215, label %strlen_slow62, label %strlen_chk60
strlen_chk60:
    %t216 = sub i64 %t209, 8
    %t218 = inttoptr i64 %t216 to ptr
    %t217 = load i64, ptr %t218
    %t219 = lshr i64 %t217, 61
    %t220 = and i64 %t219, 3
    %t222 = icmp eq i64 %t220, 1
    %t221 = zext i1 %t222 to i32
    %t223 = icmp ne i32 %t221, 0
    br i1 %t223, label %strlen_fast61, label %strlen_slow62
strlen_fast61:
    %t224 = and i64 %t217, 4503599627370495
    store i64 %t224, ptr %t212
    br label %strlen_done63
strlen_slow62:
    %t225 = call i64 @nox_str_char_count(i64 %t209)
    store i64 %t225, ptr %t212
    br label %strlen_done63
strlen_done63:
    %t226 = load i64, ptr %t212
    %t227 = call i64 @nox_str_slice_op(i64 %rt, i64 %t208, i64 10, i32 1, i64 %t226, i32 1, i64 0, i32 0)
    %t228 = add i64 %t207, 64
    %t230 = inttoptr i64 %t228 to ptr
    %t229 = load i64, ptr %t230
    %t231 = inttoptr i64 %t228 to ptr
    store i64 %t227, ptr %t231
    %t233 = icmp eq i64 %t229, 0
    %t232 = zext i1 %t233 to i32
    %t234 = icmp ne i32 %t232, 0
    br i1 %t234, label %release_skip65, label %release64
release64:
    %t235 = sub i64 %t229, 16
    %t237 = inttoptr i64 %t235 to ptr
    %t236 = load atomic i64, ptr %t237 monotonic, align 8
    %t239 = icmp sge i64 %t236, 536870912
    %t238 = zext i1 %t239 to i32
    %t240 = icmp ne i32 %t238, 0
    br i1 %t240, label %str_free_done69, label %str_rel_atomic70
str_rel_atomic70:
    %t241 = sub i64 %t229, 16
    %t242 = inttoptr i64 %t241 to ptr
    %t243 = load i64, ptr %t242, align 8
    %t244 = sub i64 %t243, 1
    store i64 %t244, ptr %t242, align 8
    %t246 = icmp sle i64 %t244, 0
    %t245 = zext i1 %t246 to i32
    %t247 = icmp ne i32 %t245, 0
    br i1 %t247, label %str_free67, label %str_free_skip68
str_free67:
    call void @nox_str_free_now(i64 %rt, i64 %t229)
    br label %str_free_done69
str_free_skip68:
    br label %str_free_done69
str_free_done69:
    br label %release_done66
release_skip65:
    br label %release_done66
release_done66:
    br label %if_end44
if_elif59:
    %t248 = load i64, ptr %t7
    %t249 = add i64 ptrtoint (ptr @str6 to i64), 16
    %t251 = call i64 @nox_strings_starts_with_raw(i64 %t248, i64 %t249)
    %t252 = icmp ne i64 %t251, 0
    %t250 = zext i1 %t252 to i32
    %t253 = icmp ne i32 %t250, 0
    br i1 %t253, label %if_elif_body71, label %if_elif72
if_elif_body71:
    %t254 = load i64, ptr %t1
    %t255 = load i64, ptr %t7
    %t256 = load i64, ptr %t7
    %t261 = icmp eq i64 %t256, 0
    %t260 = zext i1 %t261 to i32
    %t262 = icmp ne i32 %t260, 0
    br i1 %t262, label %strlen_slow75, label %strlen_chk73
strlen_chk73:
    %t263 = sub i64 %t256, 8
    %t265 = inttoptr i64 %t263 to ptr
    %t264 = load i64, ptr %t265
    %t266 = lshr i64 %t264, 61
    %t267 = and i64 %t266, 3
    %t269 = icmp eq i64 %t267, 1
    %t268 = zext i1 %t269 to i32
    %t270 = icmp ne i32 %t268, 0
    br i1 %t270, label %strlen_fast74, label %strlen_slow75
strlen_fast74:
    %t271 = and i64 %t264, 4503599627370495
    store i64 %t271, ptr %t259
    br label %strlen_done76
strlen_slow75:
    %t272 = call i64 @nox_str_char_count(i64 %t256)
    store i64 %t272, ptr %t259
    br label %strlen_done76
strlen_done76:
    %t273 = load i64, ptr %t259
    %t274 = call i64 @nox_str_slice_op(i64 %rt, i64 %t255, i64 22, i32 1, i64 %t273, i32 1, i64 0, i32 0)
    %t275 = add i64 %t254, 72
    %t277 = inttoptr i64 %t275 to ptr
    %t276 = load i64, ptr %t277
    %t278 = inttoptr i64 %t275 to ptr
    store i64 %t274, ptr %t278
    %t280 = icmp eq i64 %t276, 0
    %t279 = zext i1 %t280 to i32
    %t281 = icmp ne i32 %t279, 0
    br i1 %t281, label %release_skip78, label %release77
release77:
    %t282 = sub i64 %t276, 16
    %t284 = inttoptr i64 %t282 to ptr
    %t283 = load atomic i64, ptr %t284 monotonic, align 8
    %t286 = icmp sge i64 %t283, 536870912
    %t285 = zext i1 %t286 to i32
    %t287 = icmp ne i32 %t285, 0
    br i1 %t287, label %str_free_done82, label %str_rel_atomic83
str_rel_atomic83:
    %t288 = sub i64 %t276, 16
    %t289 = inttoptr i64 %t288 to ptr
    %t290 = load i64, ptr %t289, align 8
    %t291 = sub i64 %t290, 1
    store i64 %t291, ptr %t289, align 8
    %t293 = icmp sle i64 %t291, 0
    %t292 = zext i1 %t293 to i32
    %t294 = icmp ne i32 %t292, 0
    br i1 %t294, label %str_free80, label %str_free_skip81
str_free80:
    call void @nox_str_free_now(i64 %rt, i64 %t276)
    br label %str_free_done82
str_free_skip81:
    br label %str_free_done82
str_free_done82:
    br label %release_done79
release_skip78:
    br label %release_done79
release_done79:
    br label %if_end44
if_elif72:
    %t295 = load i64, ptr %t7
    %t296 = add i64 ptrtoint (ptr @str7 to i64), 16
    %t298 = call i64 @nox_strings_starts_with_raw(i64 %t295, i64 %t296)
    %t299 = icmp ne i64 %t298, 0
    %t297 = zext i1 %t299 to i32
    %t300 = icmp ne i32 %t297, 0
    br i1 %t300, label %if_elif_body84, label %if_end44
if_elif_body84:
    %t301 = load i64, ptr %t7
    %t302 = load i64, ptr %t7
    %t307 = icmp eq i64 %t302, 0
    %t306 = zext i1 %t307 to i32
    %t308 = icmp ne i32 %t306, 0
    br i1 %t308, label %strlen_slow87, label %strlen_chk85
strlen_chk85:
    %t309 = sub i64 %t302, 8
    %t311 = inttoptr i64 %t309 to ptr
    %t310 = load i64, ptr %t311
    %t312 = lshr i64 %t310, 61
    %t313 = and i64 %t312, 3
    %t315 = icmp eq i64 %t313, 1
    %t314 = zext i1 %t315 to i32
    %t316 = icmp ne i32 %t314, 0
    br i1 %t316, label %strlen_fast86, label %strlen_slow87
strlen_fast86:
    %t317 = and i64 %t310, 4503599627370495
    store i64 %t317, ptr %t305
    br label %strlen_done88
strlen_slow87:
    %t318 = call i64 @nox_str_char_count(i64 %t302)
    store i64 %t318, ptr %t305
    br label %strlen_done88
strlen_done88:
    %t319 = load i64, ptr %t305
    %t320 = call i64 @nox_str_slice_op(i64 %rt, i64 %t301, i64 2, i32 1, i64 %t319, i32 1, i64 0, i32 0)
    %t321 = load i64, ptr %t9
    %t323 = icmp eq i64 %t321, 0
    %t322 = zext i1 %t323 to i32
    %t324 = icmp ne i32 %t322, 0
    br i1 %t324, label %release_skip90, label %release89
release89:
    %t325 = sub i64 %t321, 16
    %t327 = inttoptr i64 %t325 to ptr
    %t326 = load atomic i64, ptr %t327 monotonic, align 8
    %t329 = icmp sge i64 %t326, 536870912
    %t328 = zext i1 %t329 to i32
    %t330 = icmp ne i32 %t328, 0
    br i1 %t330, label %str_free_done94, label %str_rel_atomic95
str_rel_atomic95:
    %t331 = sub i64 %t321, 16
    %t332 = inttoptr i64 %t331 to ptr
    %t333 = load i64, ptr %t332, align 8
    %t334 = sub i64 %t333, 1
    store i64 %t334, ptr %t332, align 8
    %t336 = icmp sle i64 %t334, 0
    %t335 = zext i1 %t336 to i32
    %t337 = icmp ne i32 %t335, 0
    br i1 %t337, label %str_free92, label %str_free_skip93
str_free92:
    call void @nox_str_free_now(i64 %rt, i64 %t321)
    br label %str_free_done94
str_free_skip93:
    br label %str_free_done94
str_free_done94:
    br label %release_done91
release_skip90:
    br label %release_done91
release_done91:
    store i64 0, ptr %t9
    store i64 %t320, ptr %t9
    %t338 = load i64, ptr %t9
    %t339 = add i64 ptrtoint (ptr @str8 to i64), 16
    %t340 = call i64 @nox_str_find(i64 %t338, i64 %t339)
    store i64 %t340, ptr %t11
    %t341 = load i64, ptr %t11
    %t343 = icmp slt i64 %t341, 0
    %t342 = zext i1 %t343 to i32
    %t344 = icmp ne i32 %t342, 0
    br i1 %t344, label %if_then97, label %if_else98
if_then97:
    %t345 = load i64, ptr %t1
    %t346 = add i64 %t345, 24
    %t348 = inttoptr i64 %t346 to ptr
    %t347 = load i64, ptr %t348
    %t349 = add i64 ptrtoint (ptr @str9 to i64), 16
    %t350 = load i64, ptr %t9
    %t352 = icmp eq i64 %t350, 0
    %t351 = zext i1 %t352 to i32
    %t353 = icmp ne i32 %t351, 0
    br i1 %t353, label %retain_skip100, label %retain99
retain99:
    %t354 = sub i64 %t350, 16
    %t356 = inttoptr i64 %t354 to ptr
    %t355 = load atomic i64, ptr %t356 monotonic, align 8
    %t358 = icmp sge i64 %t355, 536870912
    %t357 = zext i1 %t358 to i32
    %t359 = icmp ne i32 %t357, 0
    br i1 %t359, label %retain_done101, label %retain_bump102
retain_bump102:
    %t360 = inttoptr i64 %t354 to ptr
    %t361 = load i64, ptr %t360, align 8
    %t362 = add i64 %t361, 1
    store i64 %t362, ptr %t360, align 8
    br label %retain_done101
retain_skip100:
    br label %retain_done101
retain_done101:
    call void @nox_dict_set(i64 %rt, i64 %t347, i32 1, i32 1, i32 0, i64 %t350, i64 %t349)
    br label %if_end96
if_else98:
    %t363 = load i64, ptr %t1
    %t364 = add i64 %t363, 24
    %t366 = inttoptr i64 %t364 to ptr
    %t365 = load i64, ptr %t366
    %t367 = load i64, ptr %t9
    %t368 = load i64, ptr %t11
    %t369 = add i64 %t368, 1
    %t370 = load i64, ptr %t9
    %t375 = icmp eq i64 %t370, 0
    %t374 = zext i1 %t375 to i32
    %t376 = icmp ne i32 %t374, 0
    br i1 %t376, label %strlen_slow105, label %strlen_chk103
strlen_chk103:
    %t377 = sub i64 %t370, 8
    %t379 = inttoptr i64 %t377 to ptr
    %t378 = load i64, ptr %t379
    %t380 = lshr i64 %t378, 61
    %t381 = and i64 %t380, 3
    %t383 = icmp eq i64 %t381, 1
    %t382 = zext i1 %t383 to i32
    %t384 = icmp ne i32 %t382, 0
    br i1 %t384, label %strlen_fast104, label %strlen_slow105
strlen_fast104:
    %t385 = and i64 %t378, 4503599627370495
    store i64 %t385, ptr %t373
    br label %strlen_done106
strlen_slow105:
    %t386 = call i64 @nox_str_char_count(i64 %t370)
    store i64 %t386, ptr %t373
    br label %strlen_done106
strlen_done106:
    %t387 = load i64, ptr %t373
    %t388 = call i64 @nox_str_slice_op(i64 %rt, i64 %t367, i64 %t369, i32 1, i64 %t387, i32 1, i64 0, i32 0)
    %t389 = load i64, ptr %t9
    %t390 = load i64, ptr %t11
    %t391 = call i64 @nox_str_slice_op(i64 %rt, i64 %t389, i64 0, i32 1, i64 %t390, i32 1, i64 0, i32 0)
    call void @nox_dict_set(i64 %rt, i64 %t365, i32 1, i32 1, i32 0, i64 %t391, i64 %t388)
    br label %if_end96
if_end96:
    br label %if_end44
if_end44:
    %t392 = load i64, ptr %t3
    %t393 = add i64 %t392, 1
    store i64 %t393, ptr %t3
    br label %while_cond32
while_end34:
    %t394 = load i64, ptr %t1
    %t395 = load i64, ptr %t1
    %t396 = add i64 ptrtoint (ptr @str10 to i64), 16
    %t397 = add i64 ptrtoint (ptr @str11 to i64), 16
    %t398 = add i64 ptrtoint (ptr @str12 to i64), 16
    %t399 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    %t400 = inttoptr i64 %t399 to ptr
    store i64 2, ptr %t400
    %t401 = add i64 %t399, 8
    %t402 = inttoptr i64 %t401 to ptr
    store i64 2, ptr %t402
    %t403 = add i64 %t399, 24
    %t404 = add i64 %t399, 16
    %t405 = inttoptr i64 %t404 to ptr
    store i64 %t403, ptr %t405
    %t406 = add i64 %t399, 24
    %t407 = inttoptr i64 %t406 to ptr
    store i64 %t397, ptr %t407
    %t408 = add i64 %t399, 32
    %t409 = inttoptr i64 %t408 to ptr
    store i64 %t398, ptr %t409
    %t410 = call i64 @nox_build_Build_node(i64 %rt, i64 %t395, i64 %t396, i64 %t399)
    %t412 = icmp eq i64 %t399, 0
    %t411 = zext i1 %t412 to i32
    %t413 = icmp ne i32 %t411, 0
    br i1 %t413, label %release_skip108, label %release107
release107:
    call void @List_str_release(i64 %rt, i64 %t399)
    br label %release_done109
release_skip108:
    br label %release_done109
release_done109:
    %t414 = sub i64 %rt, 48
    %t416 = inttoptr i64 %t414 to ptr
    %t417 = load i8, ptr %t416, !tbaa !8
    %t415 = zext i8 %t417 to i32
    %t418 = sub i64 %rt, 64
    %t420 = inttoptr i64 %t418 to ptr
    %t419 = load i64, ptr %t420, !tbaa !8
    %t421 = icmp ne i32 %t415, 0
    br i1 %t421, label %exc_slow110, label %exc_fast111
exc_fast111:
    %t423 = icmp ne i64 %t419, 0
    %t422 = zext i1 %t423 to i32
    br label %exc_done112
exc_slow110:
    %t424 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done112
exc_done112:
    %t425 = phi i32 [ %t422, %exc_fast111 ], [ %t424, %exc_slow110 ]
    %t426 = icmp ne i32 %t425, 0
    br i1 %t426, label %exc_propagate113, label %exc_continue114
exc_propagate113:
    %t427 = load i64, ptr %t7
    %t429 = icmp eq i64 %t427, 0
    %t428 = zext i1 %t429 to i32
    %t430 = icmp ne i32 %t428, 0
    br i1 %t430, label %release_skip116, label %release115
release115:
    %t431 = sub i64 %t427, 16
    %t433 = inttoptr i64 %t431 to ptr
    %t432 = load atomic i64, ptr %t433 monotonic, align 8
    %t435 = icmp sge i64 %t432, 536870912
    %t434 = zext i1 %t435 to i32
    %t436 = icmp ne i32 %t434, 0
    br i1 %t436, label %str_free_done120, label %str_rel_atomic121
str_rel_atomic121:
    %t437 = sub i64 %t427, 16
    %t438 = inttoptr i64 %t437 to ptr
    %t439 = load i64, ptr %t438, align 8
    %t440 = sub i64 %t439, 1
    store i64 %t440, ptr %t438, align 8
    %t442 = icmp sle i64 %t440, 0
    %t441 = zext i1 %t442 to i32
    %t443 = icmp ne i32 %t441, 0
    br i1 %t443, label %str_free118, label %str_free_skip119
str_free118:
    call void @nox_str_free_now(i64 %rt, i64 %t427)
    br label %str_free_done120
str_free_skip119:
    br label %str_free_done120
str_free_done120:
    br label %release_done117
release_skip116:
    br label %release_done117
release_done117:
    store i64 0, ptr %t7
    %t444 = load i64, ptr %t9
    %t446 = icmp eq i64 %t444, 0
    %t445 = zext i1 %t446 to i32
    %t447 = icmp ne i32 %t445, 0
    br i1 %t447, label %release_skip123, label %release122
release122:
    %t448 = sub i64 %t444, 16
    %t450 = inttoptr i64 %t448 to ptr
    %t449 = load atomic i64, ptr %t450 monotonic, align 8
    %t452 = icmp sge i64 %t449, 536870912
    %t451 = zext i1 %t452 to i32
    %t453 = icmp ne i32 %t451, 0
    br i1 %t453, label %str_free_done127, label %str_rel_atomic128
str_rel_atomic128:
    %t454 = sub i64 %t444, 16
    %t455 = inttoptr i64 %t454 to ptr
    %t456 = load i64, ptr %t455, align 8
    %t457 = sub i64 %t456, 1
    store i64 %t457, ptr %t455, align 8
    %t459 = icmp sle i64 %t457, 0
    %t458 = zext i1 %t459 to i32
    %t460 = icmp ne i32 %t458, 0
    br i1 %t460, label %str_free125, label %str_free_skip126
str_free125:
    call void @nox_str_free_now(i64 %rt, i64 %t444)
    br label %str_free_done127
str_free_skip126:
    br label %str_free_done127
str_free_done127:
    br label %release_done124
release_skip123:
    br label %release_done124
release_done124:
    store i64 0, ptr %t9
    ret void
exc_continue114:
    %t461 = add i64 %t394, 40
    %t462 = inttoptr i64 %t461 to ptr
    store i64 %t410, ptr %t462
    %t463 = load i64, ptr %t1
    %t464 = load i64, ptr %t1
    %t465 = add i64 ptrtoint (ptr @str13 to i64), 16
    %t466 = add i64 ptrtoint (ptr @str14 to i64), 16
    %t467 = add i64 ptrtoint (ptr @str15 to i64), 16
    %t468 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    %t469 = inttoptr i64 %t468 to ptr
    store i64 2, ptr %t469
    %t470 = add i64 %t468, 8
    %t471 = inttoptr i64 %t470 to ptr
    store i64 2, ptr %t471
    %t472 = add i64 %t468, 24
    %t473 = add i64 %t468, 16
    %t474 = inttoptr i64 %t473 to ptr
    store i64 %t472, ptr %t474
    %t475 = add i64 %t468, 24
    %t476 = inttoptr i64 %t475 to ptr
    store i64 %t466, ptr %t476
    %t477 = add i64 %t468, 32
    %t478 = inttoptr i64 %t477 to ptr
    store i64 %t467, ptr %t478
    %t479 = call i64 @nox_build_Build_node(i64 %rt, i64 %t464, i64 %t465, i64 %t468)
    %t481 = icmp eq i64 %t468, 0
    %t480 = zext i1 %t481 to i32
    %t482 = icmp ne i32 %t480, 0
    br i1 %t482, label %release_skip130, label %release129
release129:
    call void @List_str_release(i64 %rt, i64 %t468)
    br label %release_done131
release_skip130:
    br label %release_done131
release_done131:
    %t483 = sub i64 %rt, 48
    %t485 = inttoptr i64 %t483 to ptr
    %t486 = load i8, ptr %t485, !tbaa !8
    %t484 = zext i8 %t486 to i32
    %t487 = sub i64 %rt, 64
    %t489 = inttoptr i64 %t487 to ptr
    %t488 = load i64, ptr %t489, !tbaa !8
    %t490 = icmp ne i32 %t484, 0
    br i1 %t490, label %exc_slow132, label %exc_fast133
exc_fast133:
    %t492 = icmp ne i64 %t488, 0
    %t491 = zext i1 %t492 to i32
    br label %exc_done134
exc_slow132:
    %t493 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done134
exc_done134:
    %t494 = phi i32 [ %t491, %exc_fast133 ], [ %t493, %exc_slow132 ]
    %t495 = icmp ne i32 %t494, 0
    br i1 %t495, label %exc_propagate135, label %exc_continue136
exc_propagate135:
    %t496 = load i64, ptr %t7
    %t498 = icmp eq i64 %t496, 0
    %t497 = zext i1 %t498 to i32
    %t499 = icmp ne i32 %t497, 0
    br i1 %t499, label %release_skip138, label %release137
release137:
    %t500 = sub i64 %t496, 16
    %t502 = inttoptr i64 %t500 to ptr
    %t501 = load atomic i64, ptr %t502 monotonic, align 8
    %t504 = icmp sge i64 %t501, 536870912
    %t503 = zext i1 %t504 to i32
    %t505 = icmp ne i32 %t503, 0
    br i1 %t505, label %str_free_done142, label %str_rel_atomic143
str_rel_atomic143:
    %t506 = sub i64 %t496, 16
    %t507 = inttoptr i64 %t506 to ptr
    %t508 = load i64, ptr %t507, align 8
    %t509 = sub i64 %t508, 1
    store i64 %t509, ptr %t507, align 8
    %t511 = icmp sle i64 %t509, 0
    %t510 = zext i1 %t511 to i32
    %t512 = icmp ne i32 %t510, 0
    br i1 %t512, label %str_free140, label %str_free_skip141
str_free140:
    call void @nox_str_free_now(i64 %rt, i64 %t496)
    br label %str_free_done142
str_free_skip141:
    br label %str_free_done142
str_free_done142:
    br label %release_done139
release_skip138:
    br label %release_done139
release_done139:
    store i64 0, ptr %t7
    %t513 = load i64, ptr %t9
    %t515 = icmp eq i64 %t513, 0
    %t514 = zext i1 %t515 to i32
    %t516 = icmp ne i32 %t514, 0
    br i1 %t516, label %release_skip145, label %release144
release144:
    %t517 = sub i64 %t513, 16
    %t519 = inttoptr i64 %t517 to ptr
    %t518 = load atomic i64, ptr %t519 monotonic, align 8
    %t521 = icmp sge i64 %t518, 536870912
    %t520 = zext i1 %t521 to i32
    %t522 = icmp ne i32 %t520, 0
    br i1 %t522, label %str_free_done149, label %str_rel_atomic150
str_rel_atomic150:
    %t523 = sub i64 %t513, 16
    %t524 = inttoptr i64 %t523 to ptr
    %t525 = load i64, ptr %t524, align 8
    %t526 = sub i64 %t525, 1
    store i64 %t526, ptr %t524, align 8
    %t528 = icmp sle i64 %t526, 0
    %t527 = zext i1 %t528 to i32
    %t529 = icmp ne i32 %t527, 0
    br i1 %t529, label %str_free147, label %str_free_skip148
str_free147:
    call void @nox_str_free_now(i64 %rt, i64 %t513)
    br label %str_free_done149
str_free_skip148:
    br label %str_free_done149
str_free_done149:
    br label %release_done146
release_skip145:
    br label %release_done146
release_done146:
    store i64 0, ptr %t9
    ret void
exc_continue136:
    %t530 = add i64 %t463, 48
    %t531 = inttoptr i64 %t530 to ptr
    store i64 %t479, ptr %t531
    %t532 = load i64, ptr %t7
    %t534 = icmp eq i64 %t532, 0
    %t533 = zext i1 %t534 to i32
    %t535 = icmp ne i32 %t533, 0
    br i1 %t535, label %release_skip152, label %release151
release151:
    %t536 = sub i64 %t532, 16
    %t538 = inttoptr i64 %t536 to ptr
    %t537 = load atomic i64, ptr %t538 monotonic, align 8
    %t540 = icmp sge i64 %t537, 536870912
    %t539 = zext i1 %t540 to i32
    %t541 = icmp ne i32 %t539, 0
    br i1 %t541, label %str_free_done156, label %str_rel_atomic157
str_rel_atomic157:
    %t542 = sub i64 %t532, 16
    %t543 = inttoptr i64 %t542 to ptr
    %t544 = load i64, ptr %t543, align 8
    %t545 = sub i64 %t544, 1
    store i64 %t545, ptr %t543, align 8
    %t547 = icmp sle i64 %t545, 0
    %t546 = zext i1 %t547 to i32
    %t548 = icmp ne i32 %t546, 0
    br i1 %t548, label %str_free154, label %str_free_skip155
str_free154:
    call void @nox_str_free_now(i64 %rt, i64 %t532)
    br label %str_free_done156
str_free_skip155:
    br label %str_free_done156
str_free_done156:
    br label %release_done153
release_skip152:
    br label %release_done153
release_done153:
    store i64 0, ptr %t7
    %t549 = load i64, ptr %t9
    %t551 = icmp eq i64 %t549, 0
    %t550 = zext i1 %t551 to i32
    %t552 = icmp ne i32 %t550, 0
    br i1 %t552, label %release_skip159, label %release158
release158:
    %t553 = sub i64 %t549, 16
    %t555 = inttoptr i64 %t553 to ptr
    %t554 = load atomic i64, ptr %t555 monotonic, align 8
    %t557 = icmp sge i64 %t554, 536870912
    %t556 = zext i1 %t557 to i32
    %t558 = icmp ne i32 %t556, 0
    br i1 %t558, label %str_free_done163, label %str_rel_atomic164
str_rel_atomic164:
    %t559 = sub i64 %t549, 16
    %t560 = inttoptr i64 %t559 to ptr
    %t561 = load i64, ptr %t560, align 8
    %t562 = sub i64 %t561, 1
    store i64 %t562, ptr %t560, align 8
    %t564 = icmp sle i64 %t562, 0
    %t563 = zext i1 %t564 to i32
    %t565 = icmp ne i32 %t563, 0
    br i1 %t565, label %str_free161, label %str_free_skip162
str_free161:
    call void @nox_str_free_now(i64 %rt, i64 %t549)
    br label %str_free_done163
str_free_skip162:
    br label %str_free_done163
str_free_done163:
    br label %release_done160
release_skip159:
    br label %release_done160
release_done160:
    store i64 0, ptr %t9
    br label %fn_end165
fn_end165:
    ret void
}
define i64 @nox_build_Build_node(i64 %rt, i64 %p_self, i64 %p_kind, i64 %p_fields) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    %t27 = alloca [64 x i8], align 8
    store i64 0, ptr %t9
    store i64 %p_self, ptr %t1
    store i64 %p_kind, ptr %t3
    store i64 %p_fields, ptr %t5
    %t14 = load i64, ptr %t1
    %t15 = add i64 %t14, 16
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    store i64 %t16, ptr %t7
    %t18 = load i64, ptr %t1
    %t19 = load i64, ptr %t1
    %t20 = add i64 %t19, 16
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t23 = add i64 %t21, 1
    %t24 = add i64 %t18, 16
    %t25 = inttoptr i64 %t24 to ptr
    store i64 %t23, ptr %t25
    %t28 = add i64 ptrtoint (ptr @str16 to i64), 16
    %t30 = ptrtoint ptr %t27 to i64
    %t29 = add i64 %t30, 0
    %t31 = inttoptr i64 %t29 to ptr
    store i64 0, ptr %t31
    %t33 = ptrtoint ptr %t27 to i64
    %t32 = add i64 %t33, 8
    %t34 = inttoptr i64 %t32 to ptr
    store i64 %t28, ptr %t34
    %t35 = load i64, ptr %t7
    %t37 = ptrtoint ptr %t27 to i64
    %t36 = add i64 %t37, 16
    %t38 = inttoptr i64 %t36 to ptr
    store i64 1, ptr %t38
    %t40 = ptrtoint ptr %t27 to i64
    %t39 = add i64 %t40, 24
    %t41 = inttoptr i64 %t39 to ptr
    store i64 %t35, ptr %t41
    %t42 = add i64 ptrtoint (ptr @str17 to i64), 16
    %t44 = ptrtoint ptr %t27 to i64
    %t43 = add i64 %t44, 32
    %t45 = inttoptr i64 %t43 to ptr
    store i64 0, ptr %t45
    %t47 = ptrtoint ptr %t27 to i64
    %t46 = add i64 %t47, 40
    %t48 = inttoptr i64 %t46 to ptr
    store i64 %t42, ptr %t48
    %t49 = load i64, ptr %t3
    %t51 = ptrtoint ptr %t27 to i64
    %t50 = add i64 %t51, 48
    %t52 = inttoptr i64 %t50 to ptr
    store i64 0, ptr %t52
    %t54 = ptrtoint ptr %t27 to i64
    %t53 = add i64 %t54, 56
    %t55 = inttoptr i64 %t53 to ptr
    store i64 %t49, ptr %t55
    %t57 = ptrtoint ptr %t27 to i64
    %t56 = call i64 @nox_str_concat_n(i64 %rt, i64 %t57, i64 4)
    %t58 = load i64, ptr %t9
    %t60 = icmp eq i64 %t58, 0
    %t59 = zext i1 %t60 to i32
    %t61 = icmp ne i32 %t59, 0
    br i1 %t61, label %release_skip1, label %release0
release0:
    %t62 = sub i64 %t58, 16
    %t64 = inttoptr i64 %t62 to ptr
    %t63 = load atomic i64, ptr %t64 monotonic, align 8
    %t66 = icmp sge i64 %t63, 536870912
    %t65 = zext i1 %t66 to i32
    %t67 = icmp ne i32 %t65, 0
    br i1 %t67, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t68 = sub i64 %t58, 16
    %t69 = inttoptr i64 %t68 to ptr
    %t70 = load i64, ptr %t69, align 8
    %t71 = sub i64 %t70, 1
    store i64 %t71, ptr %t69, align 8
    %t73 = icmp sle i64 %t71, 0
    %t72 = zext i1 %t73 to i32
    %t74 = icmp ne i32 %t72, 0
    br i1 %t74, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t58)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    store i64 0, ptr %t9
    store i64 %t56, ptr %t9
    store i64 0, ptr %t13
    %t75 = load i64, ptr %t5
    %t77 = inttoptr i64 %t75 to ptr
    %t76 = load i64, ptr %t77
    br label %forlist_cond7
forlist_cond7:
    %t78 = load i64, ptr %t13
    %t80 = icmp slt i64 %t78, %t76
    %t79 = zext i1 %t80 to i32
    %t81 = icmp ne i32 %t79, 0
    br i1 %t81, label %forlist_body8, label %forlist_end9
forlist_body8:
    %t82 = shl i64 %t78, 3
    %t83 = add i64 %t75, 16
    %t85 = inttoptr i64 %t83 to ptr
    %t84 = load i64, ptr %t85, !tbaa !6
    %t86 = add i64 %t84, %t82
    %t88 = inttoptr i64 %t86 to ptr
    %t87 = load i64, ptr %t88, !tbaa !2
    store i64 %t87, ptr %t11
    %t89 = add i64 ptrtoint (ptr @str18 to i64), 16
    %t90 = load i64, ptr %t11
    %t91 = call i64 @nox_build__esc(i64 %rt, i64 %t90)
    %t92 = sub i64 %rt, 48
    %t94 = inttoptr i64 %t92 to ptr
    %t95 = load i8, ptr %t94, !tbaa !8
    %t93 = zext i8 %t95 to i32
    %t96 = sub i64 %rt, 64
    %t98 = inttoptr i64 %t96 to ptr
    %t97 = load i64, ptr %t98, !tbaa !8
    %t99 = icmp ne i32 %t93, 0
    br i1 %t99, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t101 = icmp ne i64 %t97, 0
    %t100 = zext i1 %t101 to i32
    br label %exc_done13
exc_slow11:
    %t102 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t103 = phi i32 [ %t100, %exc_fast12 ], [ %t102, %exc_slow11 ]
    %t104 = icmp ne i32 %t103, 0
    br i1 %t104, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    %t105 = load i64, ptr %t9
    %t107 = icmp eq i64 %t105, 0
    %t106 = zext i1 %t107 to i32
    %t108 = icmp ne i32 %t106, 0
    br i1 %t108, label %release_skip17, label %release16
release16:
    %t109 = sub i64 %t105, 16
    %t111 = inttoptr i64 %t109 to ptr
    %t110 = load atomic i64, ptr %t111 monotonic, align 8
    %t113 = icmp sge i64 %t110, 536870912
    %t112 = zext i1 %t113 to i32
    %t114 = icmp ne i32 %t112, 0
    br i1 %t114, label %str_free_done21, label %str_rel_atomic22
str_rel_atomic22:
    %t115 = sub i64 %t105, 16
    %t116 = inttoptr i64 %t115 to ptr
    %t117 = load i64, ptr %t116, align 8
    %t118 = sub i64 %t117, 1
    store i64 %t118, ptr %t116, align 8
    %t120 = icmp sle i64 %t118, 0
    %t119 = zext i1 %t120 to i32
    %t121 = icmp ne i32 %t119, 0
    br i1 %t121, label %str_free19, label %str_free_skip20
str_free19:
    call void @nox_str_free_now(i64 %rt, i64 %t105)
    br label %str_free_done21
str_free_skip20:
    br label %str_free_done21
str_free_done21:
    br label %release_done18
release_skip17:
    br label %release_done18
release_done18:
    store i64 0, ptr %t9
    ret i64 0
exc_continue15:
    %t122 = load i64, ptr %t9
    %t125 = icmp eq i64 %t122, 0
    %t124 = zext i1 %t125 to i32
    %t126 = icmp ne i32 %t124, 0
    br i1 %t126, label %sapp_slow27, label %sapp_hdr23
sapp_hdr23:
    %t127 = sub i64 %t122, 8
    %t129 = inttoptr i64 %t127 to ptr
    %t128 = load i64, ptr %t129
    %t130 = lshr i64 %t128, 61
    %t132 = icmp eq i64 %t130, 1
    %t131 = zext i1 %t132 to i32
    %t133 = lshr i64 %t128, 52
    %t134 = and i64 %t133, 511
    %t136 = icmp ne i64 %t134, 0
    %t135 = zext i1 %t136 to i32
    %t137 = and i32 %t131, %t135
    %t138 = icmp ne i32 %t137, 0
    br i1 %t138, label %sapp_rc24, label %sapp_slow27
sapp_rc24:
    %t139 = sub i64 %t122, 16
    %t141 = inttoptr i64 %t139 to ptr
    %t140 = load atomic i64, ptr %t141 acquire, align 8
    %t143 = icmp eq i64 %t140, 1
    %t142 = zext i1 %t143 to i32
    %t144 = icmp ne i32 %t142, 0
    br i1 %t144, label %sapp_cap25, label %sapp_slow27
sapp_cap25:
    %t145 = and i64 %t128, 4503599627370495
    %t146 = add i64 %t145, 10
    %t147 = shl i64 1, %t134
    %t149 = icmp ule i64 %t146, %t147
    %t148 = zext i1 %t149 to i32
    %t150 = icmp ne i32 %t148, 0
    br i1 %t150, label %sapp_fast26, label %sapp_slow27
sapp_fast26:
    %t151 = add i64 %t122, %t145
    %t152 = inttoptr i64 %t151 to ptr
    %t153 = trunc i32 9 to i8
    store i8 %t153, ptr %t152
    %t154 = add i64 %t151, 1
    %t155 = inttoptr i64 %t154 to ptr
    %t156 = trunc i32 0 to i8
    store i8 %t156, ptr %t155
    %t157 = add i64 %t128, 1
    %t158 = inttoptr i64 %t127 to ptr
    store i64 %t157, ptr %t158
    br label %sapp_done28
sapp_slow27:
    %t159 = call i64 @nox_str_append(i64 %rt, i64 %t122, i64 %t89)
    br label %sapp_done28
sapp_done28:
    %t123 = phi i64 [ %t122, %sapp_fast26 ], [ %t159, %sapp_slow27 ]
    %t160 = call i64 @nox_str_append(i64 %rt, i64 %t123, i64 %t91)
    store i64 %t160, ptr %t9
    %t162 = icmp eq i64 %t91, 0
    %t161 = zext i1 %t162 to i32
    %t163 = icmp ne i32 %t161, 0
    br i1 %t163, label %release_skip30, label %release29
release29:
    %t164 = sub i64 %t91, 16
    %t166 = inttoptr i64 %t164 to ptr
    %t165 = load atomic i64, ptr %t166 monotonic, align 8
    %t168 = icmp sge i64 %t165, 536870912
    %t167 = zext i1 %t168 to i32
    %t169 = icmp ne i32 %t167, 0
    br i1 %t169, label %str_free_done34, label %str_rel_atomic35
str_rel_atomic35:
    %t170 = sub i64 %t91, 16
    %t171 = inttoptr i64 %t170 to ptr
    %t172 = load i64, ptr %t171, align 8
    %t173 = sub i64 %t172, 1
    store i64 %t173, ptr %t171, align 8
    %t175 = icmp sle i64 %t173, 0
    %t174 = zext i1 %t175 to i32
    %t176 = icmp ne i32 %t174, 0
    br i1 %t176, label %str_free32, label %str_free_skip33
str_free32:
    call void @nox_str_free_now(i64 %rt, i64 %t91)
    br label %str_free_done34
str_free_skip33:
    br label %str_free_done34
str_free_done34:
    br label %release_done31
release_skip30:
    br label %release_done31
release_done31:
    br label %forlist_step10
forlist_step10:
    %t177 = load i64, ptr %t13
    %t178 = add i64 %t177, 1
    store i64 %t178, ptr %t13
    br label %forlist_cond7
forlist_end9:
    %t179 = load i64, ptr %t1
    %t180 = add i64 %t179, 8
    %t182 = inttoptr i64 %t180 to ptr
    %t181 = load i64, ptr %t182
    %t183 = load i64, ptr %t1
    %t184 = add i64 %t183, 8
    %t185 = load i64, ptr %t9
    %t187 = icmp eq i64 %t185, 0
    %t186 = zext i1 %t187 to i32
    %t188 = icmp ne i32 %t186, 0
    br i1 %t188, label %retain_skip37, label %retain36
retain36:
    %t189 = sub i64 %t185, 16
    %t191 = inttoptr i64 %t189 to ptr
    %t190 = load atomic i64, ptr %t191 monotonic, align 8
    %t193 = icmp sge i64 %t190, 536870912
    %t192 = zext i1 %t193 to i32
    %t194 = icmp ne i32 %t192, 0
    br i1 %t194, label %retain_done38, label %retain_bump39
retain_bump39:
    %t195 = inttoptr i64 %t189 to ptr
    %t196 = load i64, ptr %t195, align 8
    %t197 = add i64 %t196, 1
    store i64 %t197, ptr %t195, align 8
    br label %retain_done38
retain_skip37:
    br label %retain_done38
retain_done38:
    %t199 = inttoptr i64 %t184 to ptr
    %t198 = load i64, ptr %t199
    %t201 = inttoptr i64 %t198 to ptr
    %t200 = load i64, ptr %t201, !tbaa !1
    %t202 = add i64 %t198, 8
    %t204 = inttoptr i64 %t202 to ptr
    %t203 = load i64, ptr %t204, !tbaa !1
    %t206 = icmp sge i64 %t200, %t203
    %t205 = zext i1 %t206 to i32
    %t207 = icmp ne i32 %t205, 0
    br i1 %t207, label %append_grow40, label %append_write41, !prof !0
append_write41:
    %t212 = mul i64 %t200, 8
    %t213 = add i64 %t198, 16
    %t215 = inttoptr i64 %t213 to ptr
    %t214 = load i64, ptr %t215, !tbaa !6
    %t216 = add i64 %t214, %t212
    %t217 = inttoptr i64 %t216 to ptr
    store i64 %t185, ptr %t217, !tbaa !2
    %t218 = add i64 %t200, 1
    %t219 = inttoptr i64 %t198 to ptr
    store i64 %t218, ptr %t219, !tbaa !1
    %t220 = load i64, ptr %t7
    %t221 = load i64, ptr %t9
    %t223 = icmp eq i64 %t221, 0
    %t222 = zext i1 %t223 to i32
    %t224 = icmp ne i32 %t222, 0
    br i1 %t224, label %release_skip44, label %release43
release43:
    %t225 = sub i64 %t221, 16
    %t227 = inttoptr i64 %t225 to ptr
    %t226 = load atomic i64, ptr %t227 monotonic, align 8
    %t229 = icmp sge i64 %t226, 536870912
    %t228 = zext i1 %t229 to i32
    %t230 = icmp ne i32 %t228, 0
    br i1 %t230, label %str_free_done48, label %str_rel_atomic49
str_rel_atomic49:
    %t231 = sub i64 %t221, 16
    %t232 = inttoptr i64 %t231 to ptr
    %t233 = load i64, ptr %t232, align 8
    %t234 = sub i64 %t233, 1
    store i64 %t234, ptr %t232, align 8
    %t236 = icmp sle i64 %t234, 0
    %t235 = zext i1 %t236 to i32
    %t237 = icmp ne i32 %t235, 0
    br i1 %t237, label %str_free46, label %str_free_skip47
str_free46:
    call void @nox_str_free_now(i64 %rt, i64 %t221)
    br label %str_free_done48
str_free_skip47:
    br label %str_free_done48
str_free_done48:
    br label %release_done45
release_skip44:
    br label %release_done45
release_done45:
    store i64 0, ptr %t9
    ret i64 %t220
after_return50:
    %t238 = load i64, ptr %t9
    %t240 = icmp eq i64 %t238, 0
    %t239 = zext i1 %t240 to i32
    %t241 = icmp ne i32 %t239, 0
    br i1 %t241, label %release_skip52, label %release51
release51:
    %t242 = sub i64 %t238, 16
    %t244 = inttoptr i64 %t242 to ptr
    %t243 = load atomic i64, ptr %t244 monotonic, align 8
    %t246 = icmp sge i64 %t243, 536870912
    %t245 = zext i1 %t246 to i32
    %t247 = icmp ne i32 %t245, 0
    br i1 %t247, label %str_free_done56, label %str_rel_atomic57
str_rel_atomic57:
    %t248 = sub i64 %t238, 16
    %t249 = inttoptr i64 %t248 to ptr
    %t250 = load i64, ptr %t249, align 8
    %t251 = sub i64 %t250, 1
    store i64 %t251, ptr %t249, align 8
    %t253 = icmp sle i64 %t251, 0
    %t252 = zext i1 %t253 to i32
    %t254 = icmp ne i32 %t252, 0
    br i1 %t254, label %str_free54, label %str_free_skip55
str_free54:
    call void @nox_str_free_now(i64 %rt, i64 %t238)
    br label %str_free_done56
str_free_skip55:
    br label %str_free_done56
str_free_done56:
    br label %release_done53
release_skip52:
    br label %release_done53
release_done53:
    store i64 0, ptr %t9
    br label %fn_end58
fn_end58:
    ret i64 0
append_grow40:
    %t208 = call i64 @nox_list_grow(i64 %rt, i64 %t198, i64 8)
    %t210 = icmp eq i64 %t208, 0
    %t209 = zext i1 %t210 to i32
    %t211 = icmp ne i32 %t209, 0
    br i1 %t211, label %append_oom42, label %append_write41
append_oom42:
    call void @nox_out_of_memory()
    ret i64 0
}
define void @nox_build_Build_edge(i64 %rt, i64 %p_self, i64 %p_tag, i64 %p_id, i64 %p_value) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t15 = alloca [80 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_tag, ptr %t3
    store i64 %p_id, ptr %t5
    store i64 %p_value, ptr %t7
    %t8 = load i64, ptr %t1
    %t9 = add i64 %t8, 8
    %t11 = inttoptr i64 %t9 to ptr
    %t10 = load i64, ptr %t11
    %t12 = load i64, ptr %t1
    %t13 = add i64 %t12, 8
    %t16 = load i64, ptr %t3
    %t18 = ptrtoint ptr %t15 to i64
    %t17 = add i64 %t18, 0
    %t19 = inttoptr i64 %t17 to ptr
    store i64 0, ptr %t19
    %t21 = ptrtoint ptr %t15 to i64
    %t20 = add i64 %t21, 8
    %t22 = inttoptr i64 %t20 to ptr
    store i64 %t16, ptr %t22
    %t23 = add i64 ptrtoint (ptr @str19 to i64), 16
    %t25 = ptrtoint ptr %t15 to i64
    %t24 = add i64 %t25, 16
    %t26 = inttoptr i64 %t24 to ptr
    store i64 0, ptr %t26
    %t28 = ptrtoint ptr %t15 to i64
    %t27 = add i64 %t28, 24
    %t29 = inttoptr i64 %t27 to ptr
    store i64 %t23, ptr %t29
    %t30 = load i64, ptr %t5
    %t32 = ptrtoint ptr %t15 to i64
    %t31 = add i64 %t32, 32
    %t33 = inttoptr i64 %t31 to ptr
    store i64 1, ptr %t33
    %t35 = ptrtoint ptr %t15 to i64
    %t34 = add i64 %t35, 40
    %t36 = inttoptr i64 %t34 to ptr
    store i64 %t30, ptr %t36
    %t37 = add i64 ptrtoint (ptr @str20 to i64), 16
    %t39 = ptrtoint ptr %t15 to i64
    %t38 = add i64 %t39, 48
    %t40 = inttoptr i64 %t38 to ptr
    store i64 0, ptr %t40
    %t42 = ptrtoint ptr %t15 to i64
    %t41 = add i64 %t42, 56
    %t43 = inttoptr i64 %t41 to ptr
    store i64 %t37, ptr %t43
    %t44 = load i64, ptr %t7
    %t45 = call i64 @nox_build__esc(i64 %rt, i64 %t44)
    %t46 = sub i64 %rt, 48
    %t48 = inttoptr i64 %t46 to ptr
    %t49 = load i8, ptr %t48, !tbaa !8
    %t47 = zext i8 %t49 to i32
    %t50 = sub i64 %rt, 64
    %t52 = inttoptr i64 %t50 to ptr
    %t51 = load i64, ptr %t52, !tbaa !8
    %t53 = icmp ne i32 %t47, 0
    br i1 %t53, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t55 = icmp ne i64 %t51, 0
    %t54 = zext i1 %t55 to i32
    br label %exc_done2
exc_slow0:
    %t56 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t57 = phi i32 [ %t54, %exc_fast1 ], [ %t56, %exc_slow0 ]
    %t58 = icmp ne i32 %t57, 0
    br i1 %t58, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    ret void
exc_continue4:
    %t60 = ptrtoint ptr %t15 to i64
    %t59 = add i64 %t60, 64
    %t61 = inttoptr i64 %t59 to ptr
    store i64 0, ptr %t61
    %t63 = ptrtoint ptr %t15 to i64
    %t62 = add i64 %t63, 72
    %t64 = inttoptr i64 %t62 to ptr
    store i64 %t45, ptr %t64
    %t66 = ptrtoint ptr %t15 to i64
    %t65 = call i64 @nox_str_concat_n(i64 %rt, i64 %t66, i64 5)
    %t68 = icmp eq i64 %t45, 0
    %t67 = zext i1 %t68 to i32
    %t69 = icmp ne i32 %t67, 0
    br i1 %t69, label %release_skip6, label %release5
release5:
    %t70 = sub i64 %t45, 16
    %t72 = inttoptr i64 %t70 to ptr
    %t71 = load atomic i64, ptr %t72 monotonic, align 8
    %t74 = icmp sge i64 %t71, 536870912
    %t73 = zext i1 %t74 to i32
    %t75 = icmp ne i32 %t73, 0
    br i1 %t75, label %str_free_done10, label %str_rel_atomic11
str_rel_atomic11:
    %t76 = sub i64 %t45, 16
    %t77 = inttoptr i64 %t76 to ptr
    %t78 = load i64, ptr %t77, align 8
    %t79 = sub i64 %t78, 1
    store i64 %t79, ptr %t77, align 8
    %t81 = icmp sle i64 %t79, 0
    %t80 = zext i1 %t81 to i32
    %t82 = icmp ne i32 %t80, 0
    br i1 %t82, label %str_free8, label %str_free_skip9
str_free8:
    call void @nox_str_free_now(i64 %rt, i64 %t45)
    br label %str_free_done10
str_free_skip9:
    br label %str_free_done10
str_free_done10:
    br label %release_done7
release_skip6:
    br label %release_done7
release_done7:
    %t84 = inttoptr i64 %t13 to ptr
    %t83 = load i64, ptr %t84
    %t86 = inttoptr i64 %t83 to ptr
    %t85 = load i64, ptr %t86, !tbaa !1
    %t87 = add i64 %t83, 8
    %t89 = inttoptr i64 %t87 to ptr
    %t88 = load i64, ptr %t89, !tbaa !1
    %t91 = icmp sge i64 %t85, %t88
    %t90 = zext i1 %t91 to i32
    %t92 = icmp ne i32 %t90, 0
    br i1 %t92, label %append_grow12, label %append_write13, !prof !0
append_write13:
    %t97 = mul i64 %t85, 8
    %t98 = add i64 %t83, 16
    %t100 = inttoptr i64 %t98 to ptr
    %t99 = load i64, ptr %t100, !tbaa !6
    %t101 = add i64 %t99, %t97
    %t102 = inttoptr i64 %t101 to ptr
    store i64 %t65, ptr %t102, !tbaa !2
    %t103 = add i64 %t85, 1
    %t104 = inttoptr i64 %t83 to ptr
    store i64 %t103, ptr %t104, !tbaa !1
    br label %fn_end15
fn_end15:
    ret void
append_grow12:
    %t93 = call i64 @nox_list_grow(i64 %rt, i64 %t83, i64 8)
    %t95 = icmp eq i64 %t93, 0
    %t94 = zext i1 %t95 to i32
    %t96 = icmp ne i32 %t94, 0
    br i1 %t96, label %append_oom14, label %append_write13
append_oom14:
    call void @nox_out_of_memory()
    ret void
}
define void @nox_build_Build_declare(i64 %rt, i64 %p_self, i64 %p_name, i64 %p_kind, i64 %p_value, i64 %p_desc) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    %t15 = alloca [8 x i8], align 8
    %t52 = alloca [48 x i8], align 8
    %t78 = alloca [8 x i8], align 8
    %t201 = alloca [128 x i8], align 8
    store i64 0, ptr %t11
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    store i64 %p_kind, ptr %t5
    store i64 %p_value, ptr %t7
    store i64 %p_desc, ptr %t9
    %t16 = load i64, ptr %t1
    %t17 = add i64 %t16, 32
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19
    %t21 = icmp eq i64 %t18, 0
    %t20 = zext i1 %t21 to i32
    %t22 = icmp ne i32 %t20, 0
    br i1 %t22, label %retain_skip1, label %retain0
retain0:
    %t23 = sub i64 %t18, 8
    %t24 = inttoptr i64 %t23 to ptr
    %t25 = load i64, ptr %t24, align 8
    %t26 = add i64 %t25, 1
    store i64 %t26, ptr %t24, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t27 = load i64, ptr %t11
    %t29 = icmp eq i64 %t27, 0
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %release_skip4, label %release3
release3:
    call void @List_str_release(i64 %rt, i64 %t27)
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    store i64 0, ptr %t11
    store i64 %t18, ptr %t11
    store i64 0, ptr %t15
    %t31 = load i64, ptr %t11
    %t33 = inttoptr i64 %t31 to ptr
    %t32 = load i64, ptr %t33
    br label %forlist_cond6
forlist_cond6:
    %t34 = load i64, ptr %t15
    %t36 = icmp slt i64 %t34, %t32
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %forlist_body7, label %forlist_end8
forlist_body7:
    %t38 = shl i64 %t34, 3
    %t39 = add i64 %t31, 16
    %t41 = inttoptr i64 %t39 to ptr
    %t40 = load i64, ptr %t41, !tbaa !6
    %t42 = add i64 %t40, %t38
    %t44 = inttoptr i64 %t42 to ptr
    %t43 = load i64, ptr %t44, !tbaa !2
    store i64 %t43, ptr %t13
    %t45 = load i64, ptr %t13
    %t46 = load i64, ptr %t3
    %t47 = call i32 @nox_str_eq(i64 %t45, i64 %t46)
    %t49 = icmp ne i32 %t47, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %if_then11, label %if_end10
if_then11:
    %t53 = add i64 ptrtoint (ptr @str21 to i64), 16
    %t55 = ptrtoint ptr %t52 to i64
    %t54 = add i64 %t55, 0
    %t56 = inttoptr i64 %t54 to ptr
    store i64 0, ptr %t56
    %t58 = ptrtoint ptr %t52 to i64
    %t57 = add i64 %t58, 8
    %t59 = inttoptr i64 %t57 to ptr
    store i64 %t53, ptr %t59
    %t60 = load i64, ptr %t3
    %t62 = ptrtoint ptr %t52 to i64
    %t61 = add i64 %t62, 16
    %t63 = inttoptr i64 %t61 to ptr
    store i64 0, ptr %t63
    %t65 = ptrtoint ptr %t52 to i64
    %t64 = add i64 %t65, 24
    %t66 = inttoptr i64 %t64 to ptr
    store i64 %t60, ptr %t66
    %t67 = add i64 ptrtoint (ptr @str22 to i64), 16
    %t69 = ptrtoint ptr %t52 to i64
    %t68 = add i64 %t69, 32
    %t70 = inttoptr i64 %t68 to ptr
    store i64 0, ptr %t70
    %t72 = ptrtoint ptr %t52 to i64
    %t71 = add i64 %t72, 40
    %t73 = inttoptr i64 %t71 to ptr
    store i64 %t67, ptr %t73
    %t75 = ptrtoint ptr %t52 to i64
    %t74 = call i64 @nox_str_concat_n(i64 %rt, i64 %t75, i64 3)
    %t79 = sub i64 %rt, 24
    %t81 = inttoptr i64 %t79 to ptr
    %t80 = load i64, ptr %t81
    %t83 = icmp eq i64 %t80, 0
    %t82 = zext i1 %t83 to i32
    %t84 = icmp ne i32 %t82, 0
    br i1 %t84, label %calloc_slow12, label %calloc_chk13
calloc_chk13:
    %t85 = sub i64 %rt, 32
    %t87 = inttoptr i64 %t85 to ptr
    %t86 = load i64, ptr %t87
    %t88 = add i64 %t86, 16
    %t90 = inttoptr i64 %t88 to ptr
    %t89 = load i64, ptr %t90
    %t92 = icmp ne i64 %t89, 0
    %t91 = zext i1 %t92 to i32
    %t93 = icmp ne i32 %t91, 0
    br i1 %t93, label %calloc_pop14, label %calloc_slow12
calloc_pop14:
    %t95 = inttoptr i64 %t89 to ptr
    %t94 = load i64, ptr %t95
    %t96 = inttoptr i64 %t88 to ptr
    store i64 %t94, ptr %t96
    %t97 = inttoptr i64 %t89 to ptr
    store i64 1, ptr %t97
    %t98 = add i64 %t89, 8
    store i64 %t98, ptr %t78
    br label %calloc_done15
calloc_slow12:
    %t99 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t99, ptr %t78
    br label %calloc_done15
calloc_done15:
    %t100 = load i64, ptr %t78
    %t101 = inttoptr i64 %t100 to ptr
    store i64 8, ptr %t101
    %t102 = add i64 %t100, 8
    %t103 = inttoptr i64 %t102 to ptr
    store i64 ptrtoint (ptr @nox_build_BuildError_vtable to i64), ptr %t103
    %t104 = add i64 %t100, 16
    %t105 = inttoptr i64 %t104 to ptr
    store i64 0, ptr %t105
    %t106 = add i64 %t100, 24
    %t107 = inttoptr i64 %t106 to ptr
    store i64 0, ptr %t107
    %t108 = add i64 %t100, 32
    %t109 = inttoptr i64 %t108 to ptr
    store i64 0, ptr %t109
    call void @Exception___init___c(i64 %rt, i64 %t100, i64 %t74)
    %t110 = call i32 @nox_exception_pending(i64 %rt)
    %t111 = icmp ne i32 %t110, 0
    br i1 %t111, label %ctor_init_failed16, label %ctor_init_cont17
ctor_init_failed16:
    %t113 = icmp eq i64 %t100, 0
    %t112 = zext i1 %t113 to i32
    %t114 = icmp ne i32 %t112, 0
    br i1 %t114, label %release_skip19, label %release18
release18:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t100)
    br label %release_done20
release_skip19:
    br label %release_done20
release_done20:
    br label %ctor_init_cont17
ctor_init_cont17:
    %t115 = sub i64 %rt, 48
    %t117 = inttoptr i64 %t115 to ptr
    %t118 = load i8, ptr %t117, !tbaa !8
    %t116 = zext i8 %t118 to i32
    %t119 = sub i64 %rt, 64
    %t121 = inttoptr i64 %t119 to ptr
    %t120 = load i64, ptr %t121, !tbaa !8
    %t122 = icmp ne i32 %t116, 0
    br i1 %t122, label %exc_slow21, label %exc_fast22
exc_fast22:
    %t124 = icmp ne i64 %t120, 0
    %t123 = zext i1 %t124 to i32
    br label %exc_done23
exc_slow21:
    %t125 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done23
exc_done23:
    %t126 = phi i32 [ %t123, %exc_fast22 ], [ %t125, %exc_slow21 ]
    %t127 = icmp ne i32 %t126, 0
    br i1 %t127, label %exc_propagate24, label %exc_continue25
exc_propagate24:
    %t128 = load i64, ptr %t11
    %t130 = icmp eq i64 %t128, 0
    %t129 = zext i1 %t130 to i32
    %t131 = icmp ne i32 %t129, 0
    br i1 %t131, label %release_skip27, label %release26
release26:
    call void @List_str_release(i64 %rt, i64 %t128)
    br label %release_done28
release_skip27:
    br label %release_done28
release_done28:
    store i64 0, ptr %t11
    ret void
exc_continue25:
    %t132 = add i64 %t100, 24
    %t133 = inttoptr i64 %t132 to ptr
    store i64 96, ptr %t133
    call void @nox_raise(i64 %rt, i64 %t100, i64 96)
    %t134 = sub i64 %rt, 48
    %t136 = inttoptr i64 %t134 to ptr
    %t137 = load i8, ptr %t136, !tbaa !8
    %t135 = zext i8 %t137 to i32
    %t138 = sub i64 %rt, 64
    %t140 = inttoptr i64 %t138 to ptr
    %t139 = load i64, ptr %t140, !tbaa !8
    %t141 = icmp ne i32 %t135, 0
    br i1 %t141, label %exc_slow29, label %exc_fast30
exc_fast30:
    %t143 = icmp ne i64 %t139, 0
    %t142 = zext i1 %t143 to i32
    br label %exc_done31
exc_slow29:
    %t144 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done31
exc_done31:
    %t145 = phi i32 [ %t142, %exc_fast30 ], [ %t144, %exc_slow29 ]
    %t146 = icmp ne i32 %t145, 0
    br i1 %t146, label %exc_propagate32, label %exc_continue33
exc_propagate32:
    %t147 = load i64, ptr %t11
    %t149 = icmp eq i64 %t147, 0
    %t148 = zext i1 %t149 to i32
    %t150 = icmp ne i32 %t148, 0
    br i1 %t150, label %release_skip35, label %release34
release34:
    call void @List_str_release(i64 %rt, i64 %t147)
    br label %release_done36
release_skip35:
    br label %release_done36
release_done36:
    store i64 0, ptr %t11
    ret void
exc_continue33:
    br label %if_end10
if_end10:
    br label %forlist_step9
forlist_step9:
    %t151 = load i64, ptr %t15
    %t152 = add i64 %t151, 1
    store i64 %t152, ptr %t15
    br label %forlist_cond6
forlist_end8:
    %t153 = load i64, ptr %t1
    %t154 = add i64 %t153, 32
    %t156 = inttoptr i64 %t154 to ptr
    %t155 = load i64, ptr %t156
    %t157 = load i64, ptr %t1
    %t158 = add i64 %t157, 32
    %t159 = load i64, ptr %t3
    %t161 = icmp eq i64 %t159, 0
    %t160 = zext i1 %t161 to i32
    %t162 = icmp ne i32 %t160, 0
    br i1 %t162, label %retain_skip38, label %retain37
retain37:
    %t163 = sub i64 %t159, 16
    %t165 = inttoptr i64 %t163 to ptr
    %t164 = load atomic i64, ptr %t165 monotonic, align 8
    %t167 = icmp sge i64 %t164, 536870912
    %t166 = zext i1 %t167 to i32
    %t168 = icmp ne i32 %t166, 0
    br i1 %t168, label %retain_done39, label %retain_bump40
retain_bump40:
    %t169 = inttoptr i64 %t163 to ptr
    %t170 = load i64, ptr %t169, align 8
    %t171 = add i64 %t170, 1
    store i64 %t171, ptr %t169, align 8
    br label %retain_done39
retain_skip38:
    br label %retain_done39
retain_done39:
    %t173 = inttoptr i64 %t158 to ptr
    %t172 = load i64, ptr %t173
    %t175 = inttoptr i64 %t172 to ptr
    %t174 = load i64, ptr %t175, !tbaa !1
    %t176 = add i64 %t172, 8
    %t178 = inttoptr i64 %t176 to ptr
    %t177 = load i64, ptr %t178, !tbaa !1
    %t180 = icmp sge i64 %t174, %t177
    %t179 = zext i1 %t180 to i32
    %t181 = icmp ne i32 %t179, 0
    br i1 %t181, label %append_grow41, label %append_write42, !prof !0
append_write42:
    %t186 = mul i64 %t174, 8
    %t187 = add i64 %t172, 16
    %t189 = inttoptr i64 %t187 to ptr
    %t188 = load i64, ptr %t189, !tbaa !6
    %t190 = add i64 %t188, %t186
    %t191 = inttoptr i64 %t190 to ptr
    store i64 %t159, ptr %t191, !tbaa !2
    %t192 = add i64 %t174, 1
    %t193 = inttoptr i64 %t172 to ptr
    store i64 %t192, ptr %t193, !tbaa !1
    %t194 = load i64, ptr %t1
    %t195 = add i64 %t194, 8
    %t197 = inttoptr i64 %t195 to ptr
    %t196 = load i64, ptr %t197
    %t198 = load i64, ptr %t1
    %t199 = add i64 %t198, 8
    %t202 = add i64 ptrtoint (ptr @str23 to i64), 16
    %t204 = ptrtoint ptr %t201 to i64
    %t203 = add i64 %t204, 0
    %t205 = inttoptr i64 %t203 to ptr
    store i64 0, ptr %t205
    %t207 = ptrtoint ptr %t201 to i64
    %t206 = add i64 %t207, 8
    %t208 = inttoptr i64 %t206 to ptr
    store i64 %t202, ptr %t208
    %t209 = load i64, ptr %t3
    %t210 = call i64 @nox_build__esc(i64 %rt, i64 %t209)
    %t211 = sub i64 %rt, 48
    %t213 = inttoptr i64 %t211 to ptr
    %t214 = load i8, ptr %t213, !tbaa !8
    %t212 = zext i8 %t214 to i32
    %t215 = sub i64 %rt, 64
    %t217 = inttoptr i64 %t215 to ptr
    %t216 = load i64, ptr %t217, !tbaa !8
    %t218 = icmp ne i32 %t212, 0
    br i1 %t218, label %exc_slow44, label %exc_fast45
exc_fast45:
    %t220 = icmp ne i64 %t216, 0
    %t219 = zext i1 %t220 to i32
    br label %exc_done46
exc_slow44:
    %t221 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done46
exc_done46:
    %t222 = phi i32 [ %t219, %exc_fast45 ], [ %t221, %exc_slow44 ]
    %t223 = icmp ne i32 %t222, 0
    br i1 %t223, label %exc_propagate47, label %exc_continue48
exc_propagate47:
    %t224 = load i64, ptr %t11
    %t226 = icmp eq i64 %t224, 0
    %t225 = zext i1 %t226 to i32
    %t227 = icmp ne i32 %t225, 0
    br i1 %t227, label %release_skip50, label %release49
release49:
    call void @List_str_release(i64 %rt, i64 %t224)
    br label %release_done51
release_skip50:
    br label %release_done51
release_done51:
    store i64 0, ptr %t11
    ret void
exc_continue48:
    %t229 = ptrtoint ptr %t201 to i64
    %t228 = add i64 %t229, 16
    %t230 = inttoptr i64 %t228 to ptr
    store i64 0, ptr %t230
    %t232 = ptrtoint ptr %t201 to i64
    %t231 = add i64 %t232, 24
    %t233 = inttoptr i64 %t231 to ptr
    store i64 %t210, ptr %t233
    %t234 = add i64 ptrtoint (ptr @str24 to i64), 16
    %t236 = ptrtoint ptr %t201 to i64
    %t235 = add i64 %t236, 32
    %t237 = inttoptr i64 %t235 to ptr
    store i64 0, ptr %t237
    %t239 = ptrtoint ptr %t201 to i64
    %t238 = add i64 %t239, 40
    %t240 = inttoptr i64 %t238 to ptr
    store i64 %t234, ptr %t240
    %t241 = load i64, ptr %t5
    %t243 = ptrtoint ptr %t201 to i64
    %t242 = add i64 %t243, 48
    %t244 = inttoptr i64 %t242 to ptr
    store i64 0, ptr %t244
    %t246 = ptrtoint ptr %t201 to i64
    %t245 = add i64 %t246, 56
    %t247 = inttoptr i64 %t245 to ptr
    store i64 %t241, ptr %t247
    %t248 = add i64 ptrtoint (ptr @str25 to i64), 16
    %t250 = ptrtoint ptr %t201 to i64
    %t249 = add i64 %t250, 64
    %t251 = inttoptr i64 %t249 to ptr
    store i64 0, ptr %t251
    %t253 = ptrtoint ptr %t201 to i64
    %t252 = add i64 %t253, 72
    %t254 = inttoptr i64 %t252 to ptr
    store i64 %t248, ptr %t254
    %t255 = load i64, ptr %t7
    %t256 = call i64 @nox_build__esc(i64 %rt, i64 %t255)
    %t257 = sub i64 %rt, 48
    %t259 = inttoptr i64 %t257 to ptr
    %t260 = load i8, ptr %t259, !tbaa !8
    %t258 = zext i8 %t260 to i32
    %t261 = sub i64 %rt, 64
    %t263 = inttoptr i64 %t261 to ptr
    %t262 = load i64, ptr %t263, !tbaa !8
    %t264 = icmp ne i32 %t258, 0
    br i1 %t264, label %exc_slow52, label %exc_fast53
exc_fast53:
    %t266 = icmp ne i64 %t262, 0
    %t265 = zext i1 %t266 to i32
    br label %exc_done54
exc_slow52:
    %t267 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done54
exc_done54:
    %t268 = phi i32 [ %t265, %exc_fast53 ], [ %t267, %exc_slow52 ]
    %t269 = icmp ne i32 %t268, 0
    br i1 %t269, label %exc_propagate55, label %exc_continue56
exc_propagate55:
    %t270 = load i64, ptr %t11
    %t272 = icmp eq i64 %t270, 0
    %t271 = zext i1 %t272 to i32
    %t273 = icmp ne i32 %t271, 0
    br i1 %t273, label %release_skip58, label %release57
release57:
    call void @List_str_release(i64 %rt, i64 %t270)
    br label %release_done59
release_skip58:
    br label %release_done59
release_done59:
    store i64 0, ptr %t11
    ret void
exc_continue56:
    %t275 = ptrtoint ptr %t201 to i64
    %t274 = add i64 %t275, 80
    %t276 = inttoptr i64 %t274 to ptr
    store i64 0, ptr %t276
    %t278 = ptrtoint ptr %t201 to i64
    %t277 = add i64 %t278, 88
    %t279 = inttoptr i64 %t277 to ptr
    store i64 %t256, ptr %t279
    %t280 = add i64 ptrtoint (ptr @str26 to i64), 16
    %t282 = ptrtoint ptr %t201 to i64
    %t281 = add i64 %t282, 96
    %t283 = inttoptr i64 %t281 to ptr
    store i64 0, ptr %t283
    %t285 = ptrtoint ptr %t201 to i64
    %t284 = add i64 %t285, 104
    %t286 = inttoptr i64 %t284 to ptr
    store i64 %t280, ptr %t286
    %t287 = load i64, ptr %t9
    %t288 = call i64 @nox_build__esc(i64 %rt, i64 %t287)
    %t289 = sub i64 %rt, 48
    %t291 = inttoptr i64 %t289 to ptr
    %t292 = load i8, ptr %t291, !tbaa !8
    %t290 = zext i8 %t292 to i32
    %t293 = sub i64 %rt, 64
    %t295 = inttoptr i64 %t293 to ptr
    %t294 = load i64, ptr %t295, !tbaa !8
    %t296 = icmp ne i32 %t290, 0
    br i1 %t296, label %exc_slow60, label %exc_fast61
exc_fast61:
    %t298 = icmp ne i64 %t294, 0
    %t297 = zext i1 %t298 to i32
    br label %exc_done62
exc_slow60:
    %t299 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done62
exc_done62:
    %t300 = phi i32 [ %t297, %exc_fast61 ], [ %t299, %exc_slow60 ]
    %t301 = icmp ne i32 %t300, 0
    br i1 %t301, label %exc_propagate63, label %exc_continue64
exc_propagate63:
    %t302 = load i64, ptr %t11
    %t304 = icmp eq i64 %t302, 0
    %t303 = zext i1 %t304 to i32
    %t305 = icmp ne i32 %t303, 0
    br i1 %t305, label %release_skip66, label %release65
release65:
    call void @List_str_release(i64 %rt, i64 %t302)
    br label %release_done67
release_skip66:
    br label %release_done67
release_done67:
    store i64 0, ptr %t11
    ret void
exc_continue64:
    %t307 = ptrtoint ptr %t201 to i64
    %t306 = add i64 %t307, 112
    %t308 = inttoptr i64 %t306 to ptr
    store i64 0, ptr %t308
    %t310 = ptrtoint ptr %t201 to i64
    %t309 = add i64 %t310, 120
    %t311 = inttoptr i64 %t309 to ptr
    store i64 %t288, ptr %t311
    %t313 = ptrtoint ptr %t201 to i64
    %t312 = call i64 @nox_str_concat_n(i64 %rt, i64 %t313, i64 8)
    %t315 = icmp eq i64 %t210, 0
    %t314 = zext i1 %t315 to i32
    %t316 = icmp ne i32 %t314, 0
    br i1 %t316, label %release_skip69, label %release68
release68:
    %t317 = sub i64 %t210, 16
    %t319 = inttoptr i64 %t317 to ptr
    %t318 = load atomic i64, ptr %t319 monotonic, align 8
    %t321 = icmp sge i64 %t318, 536870912
    %t320 = zext i1 %t321 to i32
    %t322 = icmp ne i32 %t320, 0
    br i1 %t322, label %str_free_done73, label %str_rel_atomic74
str_rel_atomic74:
    %t323 = sub i64 %t210, 16
    %t324 = inttoptr i64 %t323 to ptr
    %t325 = load i64, ptr %t324, align 8
    %t326 = sub i64 %t325, 1
    store i64 %t326, ptr %t324, align 8
    %t328 = icmp sle i64 %t326, 0
    %t327 = zext i1 %t328 to i32
    %t329 = icmp ne i32 %t327, 0
    br i1 %t329, label %str_free71, label %str_free_skip72
str_free71:
    call void @nox_str_free_now(i64 %rt, i64 %t210)
    br label %str_free_done73
str_free_skip72:
    br label %str_free_done73
str_free_done73:
    br label %release_done70
release_skip69:
    br label %release_done70
release_done70:
    %t331 = icmp eq i64 %t256, 0
    %t330 = zext i1 %t331 to i32
    %t332 = icmp ne i32 %t330, 0
    br i1 %t332, label %release_skip76, label %release75
release75:
    %t333 = sub i64 %t256, 16
    %t335 = inttoptr i64 %t333 to ptr
    %t334 = load atomic i64, ptr %t335 monotonic, align 8
    %t337 = icmp sge i64 %t334, 536870912
    %t336 = zext i1 %t337 to i32
    %t338 = icmp ne i32 %t336, 0
    br i1 %t338, label %str_free_done80, label %str_rel_atomic81
str_rel_atomic81:
    %t339 = sub i64 %t256, 16
    %t340 = inttoptr i64 %t339 to ptr
    %t341 = load i64, ptr %t340, align 8
    %t342 = sub i64 %t341, 1
    store i64 %t342, ptr %t340, align 8
    %t344 = icmp sle i64 %t342, 0
    %t343 = zext i1 %t344 to i32
    %t345 = icmp ne i32 %t343, 0
    br i1 %t345, label %str_free78, label %str_free_skip79
str_free78:
    call void @nox_str_free_now(i64 %rt, i64 %t256)
    br label %str_free_done80
str_free_skip79:
    br label %str_free_done80
str_free_done80:
    br label %release_done77
release_skip76:
    br label %release_done77
release_done77:
    %t347 = icmp eq i64 %t288, 0
    %t346 = zext i1 %t347 to i32
    %t348 = icmp ne i32 %t346, 0
    br i1 %t348, label %release_skip83, label %release82
release82:
    %t349 = sub i64 %t288, 16
    %t351 = inttoptr i64 %t349 to ptr
    %t350 = load atomic i64, ptr %t351 monotonic, align 8
    %t353 = icmp sge i64 %t350, 536870912
    %t352 = zext i1 %t353 to i32
    %t354 = icmp ne i32 %t352, 0
    br i1 %t354, label %str_free_done87, label %str_rel_atomic88
str_rel_atomic88:
    %t355 = sub i64 %t288, 16
    %t356 = inttoptr i64 %t355 to ptr
    %t357 = load i64, ptr %t356, align 8
    %t358 = sub i64 %t357, 1
    store i64 %t358, ptr %t356, align 8
    %t360 = icmp sle i64 %t358, 0
    %t359 = zext i1 %t360 to i32
    %t361 = icmp ne i32 %t359, 0
    br i1 %t361, label %str_free85, label %str_free_skip86
str_free85:
    call void @nox_str_free_now(i64 %rt, i64 %t288)
    br label %str_free_done87
str_free_skip86:
    br label %str_free_done87
str_free_done87:
    br label %release_done84
release_skip83:
    br label %release_done84
release_done84:
    %t363 = inttoptr i64 %t199 to ptr
    %t362 = load i64, ptr %t363
    %t365 = inttoptr i64 %t362 to ptr
    %t364 = load i64, ptr %t365, !tbaa !1
    %t366 = add i64 %t362, 8
    %t368 = inttoptr i64 %t366 to ptr
    %t367 = load i64, ptr %t368, !tbaa !1
    %t370 = icmp sge i64 %t364, %t367
    %t369 = zext i1 %t370 to i32
    %t371 = icmp ne i32 %t369, 0
    br i1 %t371, label %append_grow89, label %append_write90, !prof !0
append_write90:
    %t376 = mul i64 %t364, 8
    %t377 = add i64 %t362, 16
    %t379 = inttoptr i64 %t377 to ptr
    %t378 = load i64, ptr %t379, !tbaa !6
    %t380 = add i64 %t378, %t376
    %t381 = inttoptr i64 %t380 to ptr
    store i64 %t312, ptr %t381, !tbaa !2
    %t382 = add i64 %t364, 1
    %t383 = inttoptr i64 %t362 to ptr
    store i64 %t382, ptr %t383, !tbaa !1
    %t384 = load i64, ptr %t11
    %t386 = icmp eq i64 %t384, 0
    %t385 = zext i1 %t386 to i32
    %t387 = icmp ne i32 %t385, 0
    br i1 %t387, label %release_skip93, label %release92
release92:
    call void @List_str_release(i64 %rt, i64 %t384)
    br label %release_done94
release_skip93:
    br label %release_done94
release_done94:
    store i64 0, ptr %t11
    br label %fn_end95
fn_end95:
    ret void
append_grow41:
    %t182 = call i64 @nox_list_grow(i64 %rt, i64 %t172, i64 8)
    %t184 = icmp eq i64 %t182, 0
    %t183 = zext i1 %t184 to i32
    %t185 = icmp ne i32 %t183, 0
    br i1 %t185, label %append_oom43, label %append_write42
append_oom43:
    call void @nox_out_of_memory()
    ret void
append_grow89:
    %t372 = call i64 @nox_list_grow(i64 %rt, i64 %t362, i64 8)
    %t374 = icmp eq i64 %t372, 0
    %t373 = zext i1 %t374 to i32
    %t375 = icmp ne i32 %t373, 0
    br i1 %t375, label %append_oom91, label %append_write90
append_oom91:
    call void @nox_out_of_memory()
    ret void
}
define i32 @nox_build_Build_option_bool(i64 %rt, i64 %p_self, i64 %p_name, i64 %p_desc, i32 %p_default) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [4 x i8], align 4
    %t9 = alloca [4 x i8], align 4
    %t11 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    %t171 = alloca [8 x i8], align 8
    %t213 = alloca [8 x i8], align 8
    %t260 = alloca [80 x i8], align 8
    %t300 = alloca [8 x i8], align 8
    store i64 0, ptr %t11
    store i64 0, ptr %t13
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    store i64 %p_desc, ptr %t5
    store i32 %p_default, ptr %t7
    %t14 = load i32, ptr %t7
    store i32 %t14, ptr %t9
    %t15 = load i64, ptr %t3
    %t16 = load i64, ptr %t1
    %t17 = add i64 %t16, 24
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19
    %t21 = add i64 %t18, 106
    %t23 = inttoptr i64 %t21 to ptr
    %t24 = load i8, ptr %t23
    %t22 = zext i8 %t24 to i32
    %t25 = icmp ne i32 %t22, 0
    br i1 %t25, label %dict_slow2, label %dict_chk3
dict_chk3:
    %t27 = add i64 %t18, 56
    %t28 = inttoptr i64 %t27 to ptr
    %t26 = load i64, ptr %t28
    %t30 = add i64 %t18, 8
    %t31 = inttoptr i64 %t30 to ptr
    %t29 = load i64, ptr %t31
    %t33 = icmp ult i64 %t26, %t29
    %t32 = zext i1 %t33 to i32
    %t34 = icmp ne i32 %t32, 0
    br i1 %t34, label %dict_chk4, label %dict_slow2
dict_chk4:
    %t36 = inttoptr i64 %t18 to ptr
    %t35 = load i64, ptr %t36
    %t37 = shl i64 %t26, 4
    %t38 = add i64 %t35, %t37
    %t40 = inttoptr i64 %t38 to ptr
    %t39 = load i64, ptr %t40
    %t42 = icmp eq i64 %t39, %t15
    %t41 = zext i1 %t42 to i32
    %t43 = icmp ne i32 %t41, 0
    br i1 %t43, label %dict_hit1, label %dict_slow2
dict_hit1:
    br label %dict_done5
dict_slow2:
    %t44 = call i32 @nox_dict_contains(i64 %rt, i64 %t18, i32 1, i64 %t15)
    br label %dict_done5
dict_done5:
    %t20 = phi i32 [ 1, %dict_hit1 ], [ %t44, %dict_slow2 ]
    %t45 = icmp ne i32 %t20, 0
    br i1 %t45, label %if_then6, label %if_end0
if_then6:
    %t46 = load i64, ptr %t1
    %t47 = add i64 %t46, 24
    %t49 = inttoptr i64 %t47 to ptr
    %t48 = load i64, ptr %t49
    %t50 = load i64, ptr %t3
    %t52 = add i64 %t48, 106
    %t54 = inttoptr i64 %t52 to ptr
    %t55 = load i8, ptr %t54
    %t53 = zext i8 %t55 to i32
    %t56 = icmp ne i32 %t53, 0
    br i1 %t56, label %dict_slow8, label %dict_chk9
dict_chk9:
    %t58 = add i64 %t48, 56
    %t59 = inttoptr i64 %t58 to ptr
    %t57 = load i64, ptr %t59
    %t61 = add i64 %t48, 8
    %t62 = inttoptr i64 %t61 to ptr
    %t60 = load i64, ptr %t62
    %t64 = icmp ult i64 %t57, %t60
    %t63 = zext i1 %t64 to i32
    %t65 = icmp ne i32 %t63, 0
    br i1 %t65, label %dict_chk10, label %dict_slow8
dict_chk10:
    %t67 = inttoptr i64 %t48 to ptr
    %t66 = load i64, ptr %t67
    %t68 = shl i64 %t57, 4
    %t69 = add i64 %t66, %t68
    %t71 = inttoptr i64 %t69 to ptr
    %t70 = load i64, ptr %t71
    %t73 = icmp eq i64 %t70, %t50
    %t72 = zext i1 %t73 to i32
    %t74 = icmp ne i32 %t72, 0
    br i1 %t74, label %dict_hit7, label %dict_slow8
dict_hit7:
    br label %dict_done11
dict_slow8:
    %t75 = call i32 @nox_dict_contains(i64 %rt, i64 %t48, i32 1, i64 %t50)
    br label %dict_done11
dict_done11:
    %t51 = phi i32 [ 1, %dict_hit7 ], [ %t75, %dict_slow8 ]
    %t76 = icmp ne i32 %t51, 0
    br i1 %t76, label %dict_get_ok13, label %dict_get_err12
dict_get_err12:
    call void @__nox_braise_0(i64 %rt, i64 104)
    %t77 = load i64, ptr %t11
    %t79 = icmp eq i64 %t77, 0
    %t78 = zext i1 %t79 to i32
    %t80 = icmp ne i32 %t78, 0
    br i1 %t80, label %release_skip15, label %release14
release14:
    %t81 = sub i64 %t77, 16
    %t83 = inttoptr i64 %t81 to ptr
    %t82 = load atomic i64, ptr %t83 monotonic, align 8
    %t85 = icmp sge i64 %t82, 536870912
    %t84 = zext i1 %t85 to i32
    %t86 = icmp ne i32 %t84, 0
    br i1 %t86, label %str_free_done19, label %str_rel_atomic20
str_rel_atomic20:
    %t87 = sub i64 %t77, 16
    %t88 = inttoptr i64 %t87 to ptr
    %t89 = load i64, ptr %t88, align 8
    %t90 = sub i64 %t89, 1
    store i64 %t90, ptr %t88, align 8
    %t92 = icmp sle i64 %t90, 0
    %t91 = zext i1 %t92 to i32
    %t93 = icmp ne i32 %t91, 0
    br i1 %t93, label %str_free17, label %str_free_skip18
str_free17:
    call void @nox_str_free_now(i64 %rt, i64 %t77)
    br label %str_free_done19
str_free_skip18:
    br label %str_free_done19
str_free_done19:
    br label %release_done16
release_skip15:
    br label %release_done16
release_done16:
    store i64 0, ptr %t11
    %t94 = load i64, ptr %t13
    %t96 = icmp eq i64 %t94, 0
    %t95 = zext i1 %t96 to i32
    %t97 = icmp ne i32 %t95, 0
    br i1 %t97, label %release_skip22, label %release21
release21:
    %t98 = sub i64 %t94, 16
    %t100 = inttoptr i64 %t98 to ptr
    %t99 = load atomic i64, ptr %t100 monotonic, align 8
    %t102 = icmp sge i64 %t99, 536870912
    %t101 = zext i1 %t102 to i32
    %t103 = icmp ne i32 %t101, 0
    br i1 %t103, label %str_free_done26, label %str_rel_atomic27
str_rel_atomic27:
    %t104 = sub i64 %t94, 16
    %t105 = inttoptr i64 %t104 to ptr
    %t106 = load i64, ptr %t105, align 8
    %t107 = sub i64 %t106, 1
    store i64 %t107, ptr %t105, align 8
    %t109 = icmp sle i64 %t107, 0
    %t108 = zext i1 %t109 to i32
    %t110 = icmp ne i32 %t108, 0
    br i1 %t110, label %str_free24, label %str_free_skip25
str_free24:
    call void @nox_str_free_now(i64 %rt, i64 %t94)
    br label %str_free_done26
str_free_skip25:
    br label %str_free_done26
str_free_done26:
    br label %release_done23
release_skip22:
    br label %release_done23
release_done23:
    store i64 0, ptr %t13
    ret i32 0
dict_get_ok13:
    %t112 = add i64 %t48, 106
    %t114 = inttoptr i64 %t112 to ptr
    %t115 = load i8, ptr %t114
    %t113 = zext i8 %t115 to i32
    %t116 = icmp ne i32 %t113, 0
    br i1 %t116, label %dict_slow29, label %dict_chk30
dict_chk30:
    %t118 = add i64 %t48, 56
    %t119 = inttoptr i64 %t118 to ptr
    %t117 = load i64, ptr %t119
    %t121 = add i64 %t48, 8
    %t122 = inttoptr i64 %t121 to ptr
    %t120 = load i64, ptr %t122
    %t124 = icmp ult i64 %t117, %t120
    %t123 = zext i1 %t124 to i32
    %t125 = icmp ne i32 %t123, 0
    br i1 %t125, label %dict_chk31, label %dict_slow29
dict_chk31:
    %t127 = inttoptr i64 %t48 to ptr
    %t126 = load i64, ptr %t127
    %t128 = shl i64 %t117, 4
    %t129 = add i64 %t126, %t128
    %t131 = inttoptr i64 %t129 to ptr
    %t130 = load i64, ptr %t131
    %t133 = icmp eq i64 %t130, %t50
    %t132 = zext i1 %t133 to i32
    %t134 = icmp ne i32 %t132, 0
    br i1 %t134, label %dict_hit28, label %dict_slow29
dict_hit28:
    %t135 = add i64 %t129, 8
    %t137 = inttoptr i64 %t135 to ptr
    %t136 = load i64, ptr %t137
    br label %dict_done32
dict_slow29:
    %t138 = call i64 @nox_dict_get(i64 %rt, i64 %t48, i32 1, i64 %t50)
    br label %dict_done32
dict_done32:
    %t111 = phi i64 [ %t136, %dict_hit28 ], [ %t138, %dict_slow29 ]
    %t140 = icmp eq i64 %t111, 0
    %t139 = zext i1 %t140 to i32
    %t141 = icmp ne i32 %t139, 0
    br i1 %t141, label %retain_skip34, label %retain33
retain33:
    %t142 = sub i64 %t111, 16
    %t144 = inttoptr i64 %t142 to ptr
    %t143 = load atomic i64, ptr %t144 monotonic, align 8
    %t146 = icmp sge i64 %t143, 536870912
    %t145 = zext i1 %t146 to i32
    %t147 = icmp ne i32 %t145, 0
    br i1 %t147, label %retain_done35, label %retain_bump36
retain_bump36:
    %t148 = inttoptr i64 %t142 to ptr
    %t149 = load i64, ptr %t148, align 8
    %t150 = add i64 %t149, 1
    store i64 %t150, ptr %t148, align 8
    br label %retain_done35
retain_skip34:
    br label %retain_done35
retain_done35:
    %t151 = load i64, ptr %t11
    %t153 = icmp eq i64 %t151, 0
    %t152 = zext i1 %t153 to i32
    %t154 = icmp ne i32 %t152, 0
    br i1 %t154, label %release_skip38, label %release37
release37:
    %t155 = sub i64 %t151, 16
    %t157 = inttoptr i64 %t155 to ptr
    %t156 = load atomic i64, ptr %t157 monotonic, align 8
    %t159 = icmp sge i64 %t156, 536870912
    %t158 = zext i1 %t159 to i32
    %t160 = icmp ne i32 %t158, 0
    br i1 %t160, label %str_free_done42, label %str_rel_atomic43
str_rel_atomic43:
    %t161 = sub i64 %t151, 16
    %t162 = inttoptr i64 %t161 to ptr
    %t163 = load i64, ptr %t162, align 8
    %t164 = sub i64 %t163, 1
    store i64 %t164, ptr %t162, align 8
    %t166 = icmp sle i64 %t164, 0
    %t165 = zext i1 %t166 to i32
    %t167 = icmp ne i32 %t165, 0
    br i1 %t167, label %str_free40, label %str_free_skip41
str_free40:
    call void @nox_str_free_now(i64 %rt, i64 %t151)
    br label %str_free_done42
str_free_skip41:
    br label %str_free_done42
str_free_done42:
    br label %release_done39
release_skip38:
    br label %release_done39
release_done39:
    store i64 0, ptr %t11
    store i64 %t111, ptr %t11
    %t168 = load i64, ptr %t11
    %t169 = add i64 ptrtoint (ptr @str27 to i64), 16
    %t173 = inttoptr i64 %t168 to ptr
    %t174 = load i8, ptr %t173
    %t172 = zext i8 %t174 to i32
    %t176 = icmp ne i32 %t172, 116
    %t175 = zext i1 %t176 to i32
    %t177 = icmp ne i32 %t175, 0
    br i1 %t177, label %streq_false46, label %streq_next48
streq_next48:
    %t178 = add i64 %t168, 1
    %t180 = inttoptr i64 %t178 to ptr
    %t181 = load i8, ptr %t180
    %t179 = zext i8 %t181 to i32
    %t183 = icmp ne i32 %t179, 114
    %t182 = zext i1 %t183 to i32
    %t184 = icmp ne i32 %t182, 0
    br i1 %t184, label %streq_false46, label %streq_next49
streq_next49:
    %t185 = add i64 %t168, 2
    %t187 = inttoptr i64 %t185 to ptr
    %t188 = load i8, ptr %t187
    %t186 = zext i8 %t188 to i32
    %t190 = icmp ne i32 %t186, 117
    %t189 = zext i1 %t190 to i32
    %t191 = icmp ne i32 %t189, 0
    br i1 %t191, label %streq_false46, label %streq_next50
streq_next50:
    %t192 = add i64 %t168, 3
    %t194 = inttoptr i64 %t192 to ptr
    %t195 = load i8, ptr %t194
    %t193 = zext i8 %t195 to i32
    %t197 = icmp ne i32 %t193, 101
    %t196 = zext i1 %t197 to i32
    %t198 = icmp ne i32 %t196, 0
    br i1 %t198, label %streq_false46, label %streq_next51
streq_next51:
    %t199 = sub i64 %t168, 8
    %t201 = inttoptr i64 %t199 to ptr
    %t200 = load i64, ptr %t201
    %t202 = and i64 %t200, 4503599627370495
    %t204 = icmp eq i64 %t202, 4
    %t203 = zext i1 %t204 to i32
    %t205 = icmp ne i32 %t203, 0
    br i1 %t205, label %streq_true45, label %streq_false46
streq_true45:
    store i64 1, ptr %t171
    br label %streq_join47
streq_false46:
    store i64 0, ptr %t171
    br label %streq_join47
streq_join47:
    %t206 = load i64, ptr %t171
    %t208 = icmp ne i64 %t206, 0
    %t207 = zext i1 %t208 to i32
    %t209 = icmp ne i32 %t207, 0
    br i1 %t209, label %if_then52, label %if_elif53
if_then52:
    store i32 1, ptr %t9
    br label %if_end44
if_elif53:
    %t210 = load i64, ptr %t11
    %t211 = add i64 ptrtoint (ptr @str28 to i64), 16
    %t215 = inttoptr i64 %t210 to ptr
    %t216 = load i8, ptr %t215
    %t214 = zext i8 %t216 to i32
    %t218 = icmp ne i32 %t214, 102
    %t217 = zext i1 %t218 to i32
    %t219 = icmp ne i32 %t217, 0
    br i1 %t219, label %streq_false55, label %streq_next57
streq_next57:
    %t220 = add i64 %t210, 1
    %t222 = inttoptr i64 %t220 to ptr
    %t223 = load i8, ptr %t222
    %t221 = zext i8 %t223 to i32
    %t225 = icmp ne i32 %t221, 97
    %t224 = zext i1 %t225 to i32
    %t226 = icmp ne i32 %t224, 0
    br i1 %t226, label %streq_false55, label %streq_next58
streq_next58:
    %t227 = add i64 %t210, 2
    %t229 = inttoptr i64 %t227 to ptr
    %t230 = load i8, ptr %t229
    %t228 = zext i8 %t230 to i32
    %t232 = icmp ne i32 %t228, 108
    %t231 = zext i1 %t232 to i32
    %t233 = icmp ne i32 %t231, 0
    br i1 %t233, label %streq_false55, label %streq_next59
streq_next59:
    %t234 = add i64 %t210, 3
    %t236 = inttoptr i64 %t234 to ptr
    %t237 = load i8, ptr %t236
    %t235 = zext i8 %t237 to i32
    %t239 = icmp ne i32 %t235, 115
    %t238 = zext i1 %t239 to i32
    %t240 = icmp ne i32 %t238, 0
    br i1 %t240, label %streq_false55, label %streq_next60
streq_next60:
    %t241 = add i64 %t210, 4
    %t243 = inttoptr i64 %t241 to ptr
    %t244 = load i8, ptr %t243
    %t242 = zext i8 %t244 to i32
    %t246 = icmp ne i32 %t242, 101
    %t245 = zext i1 %t246 to i32
    %t247 = icmp ne i32 %t245, 0
    br i1 %t247, label %streq_false55, label %streq_next61
streq_next61:
    %t248 = sub i64 %t210, 8
    %t250 = inttoptr i64 %t248 to ptr
    %t249 = load i64, ptr %t250
    %t251 = and i64 %t249, 4503599627370495
    %t253 = icmp eq i64 %t251, 5
    %t252 = zext i1 %t253 to i32
    %t254 = icmp ne i32 %t252, 0
    br i1 %t254, label %streq_true54, label %streq_false55
streq_true54:
    store i64 1, ptr %t213
    br label %streq_join56
streq_false55:
    store i64 0, ptr %t213
    br label %streq_join56
streq_join56:
    %t255 = load i64, ptr %t213
    %t257 = icmp ne i64 %t255, 0
    %t256 = zext i1 %t257 to i32
    %t258 = icmp ne i32 %t256, 0
    br i1 %t258, label %if_elif_body62, label %if_else63
if_elif_body62:
    store i32 0, ptr %t9
    br label %if_end44
if_else63:
    %t261 = add i64 ptrtoint (ptr @str29 to i64), 16
    %t263 = ptrtoint ptr %t260 to i64
    %t262 = add i64 %t263, 0
    %t264 = inttoptr i64 %t262 to ptr
    store i64 0, ptr %t264
    %t266 = ptrtoint ptr %t260 to i64
    %t265 = add i64 %t266, 8
    %t267 = inttoptr i64 %t265 to ptr
    store i64 %t261, ptr %t267
    %t268 = load i64, ptr %t3
    %t270 = ptrtoint ptr %t260 to i64
    %t269 = add i64 %t270, 16
    %t271 = inttoptr i64 %t269 to ptr
    store i64 0, ptr %t271
    %t273 = ptrtoint ptr %t260 to i64
    %t272 = add i64 %t273, 24
    %t274 = inttoptr i64 %t272 to ptr
    store i64 %t268, ptr %t274
    %t275 = add i64 ptrtoint (ptr @str30 to i64), 16
    %t277 = ptrtoint ptr %t260 to i64
    %t276 = add i64 %t277, 32
    %t278 = inttoptr i64 %t276 to ptr
    store i64 0, ptr %t278
    %t280 = ptrtoint ptr %t260 to i64
    %t279 = add i64 %t280, 40
    %t281 = inttoptr i64 %t279 to ptr
    store i64 %t275, ptr %t281
    %t282 = load i64, ptr %t11
    %t284 = ptrtoint ptr %t260 to i64
    %t283 = add i64 %t284, 48
    %t285 = inttoptr i64 %t283 to ptr
    store i64 0, ptr %t285
    %t287 = ptrtoint ptr %t260 to i64
    %t286 = add i64 %t287, 56
    %t288 = inttoptr i64 %t286 to ptr
    store i64 %t282, ptr %t288
    %t289 = add i64 ptrtoint (ptr @str31 to i64), 16
    %t291 = ptrtoint ptr %t260 to i64
    %t290 = add i64 %t291, 64
    %t292 = inttoptr i64 %t290 to ptr
    store i64 0, ptr %t292
    %t294 = ptrtoint ptr %t260 to i64
    %t293 = add i64 %t294, 72
    %t295 = inttoptr i64 %t293 to ptr
    store i64 %t289, ptr %t295
    %t297 = ptrtoint ptr %t260 to i64
    %t296 = call i64 @nox_str_concat_n(i64 %rt, i64 %t297, i64 5)
    %t301 = sub i64 %rt, 24
    %t303 = inttoptr i64 %t301 to ptr
    %t302 = load i64, ptr %t303
    %t305 = icmp eq i64 %t302, 0
    %t304 = zext i1 %t305 to i32
    %t306 = icmp ne i32 %t304, 0
    br i1 %t306, label %calloc_slow64, label %calloc_chk65
calloc_chk65:
    %t307 = sub i64 %rt, 32
    %t309 = inttoptr i64 %t307 to ptr
    %t308 = load i64, ptr %t309
    %t310 = add i64 %t308, 16
    %t312 = inttoptr i64 %t310 to ptr
    %t311 = load i64, ptr %t312
    %t314 = icmp ne i64 %t311, 0
    %t313 = zext i1 %t314 to i32
    %t315 = icmp ne i32 %t313, 0
    br i1 %t315, label %calloc_pop66, label %calloc_slow64
calloc_pop66:
    %t317 = inttoptr i64 %t311 to ptr
    %t316 = load i64, ptr %t317
    %t318 = inttoptr i64 %t310 to ptr
    store i64 %t316, ptr %t318
    %t319 = inttoptr i64 %t311 to ptr
    store i64 1, ptr %t319
    %t320 = add i64 %t311, 8
    store i64 %t320, ptr %t300
    br label %calloc_done67
calloc_slow64:
    %t321 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t321, ptr %t300
    br label %calloc_done67
calloc_done67:
    %t322 = load i64, ptr %t300
    %t323 = inttoptr i64 %t322 to ptr
    store i64 8, ptr %t323
    %t324 = add i64 %t322, 8
    %t325 = inttoptr i64 %t324 to ptr
    store i64 ptrtoint (ptr @nox_build_BuildError_vtable to i64), ptr %t325
    %t326 = add i64 %t322, 16
    %t327 = inttoptr i64 %t326 to ptr
    store i64 0, ptr %t327
    %t328 = add i64 %t322, 24
    %t329 = inttoptr i64 %t328 to ptr
    store i64 0, ptr %t329
    %t330 = add i64 %t322, 32
    %t331 = inttoptr i64 %t330 to ptr
    store i64 0, ptr %t331
    call void @Exception___init___c(i64 %rt, i64 %t322, i64 %t296)
    %t332 = call i32 @nox_exception_pending(i64 %rt)
    %t333 = icmp ne i32 %t332, 0
    br i1 %t333, label %ctor_init_failed68, label %ctor_init_cont69
ctor_init_failed68:
    %t335 = icmp eq i64 %t322, 0
    %t334 = zext i1 %t335 to i32
    %t336 = icmp ne i32 %t334, 0
    br i1 %t336, label %release_skip71, label %release70
release70:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t322)
    br label %release_done72
release_skip71:
    br label %release_done72
release_done72:
    br label %ctor_init_cont69
ctor_init_cont69:
    %t337 = sub i64 %rt, 48
    %t339 = inttoptr i64 %t337 to ptr
    %t340 = load i8, ptr %t339, !tbaa !8
    %t338 = zext i8 %t340 to i32
    %t341 = sub i64 %rt, 64
    %t343 = inttoptr i64 %t341 to ptr
    %t342 = load i64, ptr %t343, !tbaa !8
    %t344 = icmp ne i32 %t338, 0
    br i1 %t344, label %exc_slow73, label %exc_fast74
exc_fast74:
    %t346 = icmp ne i64 %t342, 0
    %t345 = zext i1 %t346 to i32
    br label %exc_done75
exc_slow73:
    %t347 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done75
exc_done75:
    %t348 = phi i32 [ %t345, %exc_fast74 ], [ %t347, %exc_slow73 ]
    %t349 = icmp ne i32 %t348, 0
    br i1 %t349, label %exc_propagate76, label %exc_continue77
exc_propagate76:
    %t350 = load i64, ptr %t11
    %t352 = icmp eq i64 %t350, 0
    %t351 = zext i1 %t352 to i32
    %t353 = icmp ne i32 %t351, 0
    br i1 %t353, label %release_skip79, label %release78
release78:
    %t354 = sub i64 %t350, 16
    %t356 = inttoptr i64 %t354 to ptr
    %t355 = load atomic i64, ptr %t356 monotonic, align 8
    %t358 = icmp sge i64 %t355, 536870912
    %t357 = zext i1 %t358 to i32
    %t359 = icmp ne i32 %t357, 0
    br i1 %t359, label %str_free_done83, label %str_rel_atomic84
str_rel_atomic84:
    %t360 = sub i64 %t350, 16
    %t361 = inttoptr i64 %t360 to ptr
    %t362 = load i64, ptr %t361, align 8
    %t363 = sub i64 %t362, 1
    store i64 %t363, ptr %t361, align 8
    %t365 = icmp sle i64 %t363, 0
    %t364 = zext i1 %t365 to i32
    %t366 = icmp ne i32 %t364, 0
    br i1 %t366, label %str_free81, label %str_free_skip82
str_free81:
    call void @nox_str_free_now(i64 %rt, i64 %t350)
    br label %str_free_done83
str_free_skip82:
    br label %str_free_done83
str_free_done83:
    br label %release_done80
release_skip79:
    br label %release_done80
release_done80:
    store i64 0, ptr %t11
    %t367 = load i64, ptr %t13
    %t369 = icmp eq i64 %t367, 0
    %t368 = zext i1 %t369 to i32
    %t370 = icmp ne i32 %t368, 0
    br i1 %t370, label %release_skip86, label %release85
release85:
    %t371 = sub i64 %t367, 16
    %t373 = inttoptr i64 %t371 to ptr
    %t372 = load atomic i64, ptr %t373 monotonic, align 8
    %t375 = icmp sge i64 %t372, 536870912
    %t374 = zext i1 %t375 to i32
    %t376 = icmp ne i32 %t374, 0
    br i1 %t376, label %str_free_done90, label %str_rel_atomic91
str_rel_atomic91:
    %t377 = sub i64 %t367, 16
    %t378 = inttoptr i64 %t377 to ptr
    %t379 = load i64, ptr %t378, align 8
    %t380 = sub i64 %t379, 1
    store i64 %t380, ptr %t378, align 8
    %t382 = icmp sle i64 %t380, 0
    %t381 = zext i1 %t382 to i32
    %t383 = icmp ne i32 %t381, 0
    br i1 %t383, label %str_free88, label %str_free_skip89
str_free88:
    call void @nox_str_free_now(i64 %rt, i64 %t367)
    br label %str_free_done90
str_free_skip89:
    br label %str_free_done90
str_free_done90:
    br label %release_done87
release_skip86:
    br label %release_done87
release_done87:
    store i64 0, ptr %t13
    ret i32 0
exc_continue77:
    %t384 = add i64 %t322, 24
    %t385 = inttoptr i64 %t384 to ptr
    store i64 110, ptr %t385
    call void @nox_raise(i64 %rt, i64 %t322, i64 110)
    %t386 = sub i64 %rt, 48
    %t388 = inttoptr i64 %t386 to ptr
    %t389 = load i8, ptr %t388, !tbaa !8
    %t387 = zext i8 %t389 to i32
    %t390 = sub i64 %rt, 64
    %t392 = inttoptr i64 %t390 to ptr
    %t391 = load i64, ptr %t392, !tbaa !8
    %t393 = icmp ne i32 %t387, 0
    br i1 %t393, label %exc_slow92, label %exc_fast93
exc_fast93:
    %t395 = icmp ne i64 %t391, 0
    %t394 = zext i1 %t395 to i32
    br label %exc_done94
exc_slow92:
    %t396 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done94
exc_done94:
    %t397 = phi i32 [ %t394, %exc_fast93 ], [ %t396, %exc_slow92 ]
    %t398 = icmp ne i32 %t397, 0
    br i1 %t398, label %exc_propagate95, label %exc_continue96
exc_propagate95:
    %t399 = load i64, ptr %t11
    %t401 = icmp eq i64 %t399, 0
    %t400 = zext i1 %t401 to i32
    %t402 = icmp ne i32 %t400, 0
    br i1 %t402, label %release_skip98, label %release97
release97:
    %t403 = sub i64 %t399, 16
    %t405 = inttoptr i64 %t403 to ptr
    %t404 = load atomic i64, ptr %t405 monotonic, align 8
    %t407 = icmp sge i64 %t404, 536870912
    %t406 = zext i1 %t407 to i32
    %t408 = icmp ne i32 %t406, 0
    br i1 %t408, label %str_free_done102, label %str_rel_atomic103
str_rel_atomic103:
    %t409 = sub i64 %t399, 16
    %t410 = inttoptr i64 %t409 to ptr
    %t411 = load i64, ptr %t410, align 8
    %t412 = sub i64 %t411, 1
    store i64 %t412, ptr %t410, align 8
    %t414 = icmp sle i64 %t412, 0
    %t413 = zext i1 %t414 to i32
    %t415 = icmp ne i32 %t413, 0
    br i1 %t415, label %str_free100, label %str_free_skip101
str_free100:
    call void @nox_str_free_now(i64 %rt, i64 %t399)
    br label %str_free_done102
str_free_skip101:
    br label %str_free_done102
str_free_done102:
    br label %release_done99
release_skip98:
    br label %release_done99
release_done99:
    store i64 0, ptr %t11
    %t416 = load i64, ptr %t13
    %t418 = icmp eq i64 %t416, 0
    %t417 = zext i1 %t418 to i32
    %t419 = icmp ne i32 %t417, 0
    br i1 %t419, label %release_skip105, label %release104
release104:
    %t420 = sub i64 %t416, 16
    %t422 = inttoptr i64 %t420 to ptr
    %t421 = load atomic i64, ptr %t422 monotonic, align 8
    %t424 = icmp sge i64 %t421, 536870912
    %t423 = zext i1 %t424 to i32
    %t425 = icmp ne i32 %t423, 0
    br i1 %t425, label %str_free_done109, label %str_rel_atomic110
str_rel_atomic110:
    %t426 = sub i64 %t416, 16
    %t427 = inttoptr i64 %t426 to ptr
    %t428 = load i64, ptr %t427, align 8
    %t429 = sub i64 %t428, 1
    store i64 %t429, ptr %t427, align 8
    %t431 = icmp sle i64 %t429, 0
    %t430 = zext i1 %t431 to i32
    %t432 = icmp ne i32 %t430, 0
    br i1 %t432, label %str_free107, label %str_free_skip108
str_free107:
    call void @nox_str_free_now(i64 %rt, i64 %t416)
    br label %str_free_done109
str_free_skip108:
    br label %str_free_done109
str_free_done109:
    br label %release_done106
release_skip105:
    br label %release_done106
release_done106:
    store i64 0, ptr %t13
    ret i32 0
exc_continue96:
    br label %if_end44
if_end44:
    br label %if_end0
if_end0:
    %t433 = add i64 ptrtoint (ptr @str32 to i64), 16
    %t434 = load i64, ptr %t13
    %t436 = icmp eq i64 %t434, 0
    %t435 = zext i1 %t436 to i32
    %t437 = icmp ne i32 %t435, 0
    br i1 %t437, label %release_skip112, label %release111
release111:
    %t438 = sub i64 %t434, 16
    %t440 = inttoptr i64 %t438 to ptr
    %t439 = load atomic i64, ptr %t440 monotonic, align 8
    %t442 = icmp sge i64 %t439, 536870912
    %t441 = zext i1 %t442 to i32
    %t443 = icmp ne i32 %t441, 0
    br i1 %t443, label %str_free_done116, label %str_rel_atomic117
str_rel_atomic117:
    %t444 = sub i64 %t434, 16
    %t445 = inttoptr i64 %t444 to ptr
    %t446 = load i64, ptr %t445, align 8
    %t447 = sub i64 %t446, 1
    store i64 %t447, ptr %t445, align 8
    %t449 = icmp sle i64 %t447, 0
    %t448 = zext i1 %t449 to i32
    %t450 = icmp ne i32 %t448, 0
    br i1 %t450, label %str_free114, label %str_free_skip115
str_free114:
    call void @nox_str_free_now(i64 %rt, i64 %t434)
    br label %str_free_done116
str_free_skip115:
    br label %str_free_done116
str_free_done116:
    br label %release_done113
release_skip112:
    br label %release_done113
release_done113:
    store i64 0, ptr %t13
    store i64 %t433, ptr %t13
    %t451 = load i32, ptr %t9
    %t452 = icmp ne i32 %t451, 0
    br i1 %t452, label %if_then119, label %if_end118
if_then119:
    %t453 = add i64 ptrtoint (ptr @str33 to i64), 16
    %t454 = load i64, ptr %t13
    %t456 = icmp eq i64 %t454, 0
    %t455 = zext i1 %t456 to i32
    %t457 = icmp ne i32 %t455, 0
    br i1 %t457, label %release_skip121, label %release120
release120:
    %t458 = sub i64 %t454, 16
    %t460 = inttoptr i64 %t458 to ptr
    %t459 = load atomic i64, ptr %t460 monotonic, align 8
    %t462 = icmp sge i64 %t459, 536870912
    %t461 = zext i1 %t462 to i32
    %t463 = icmp ne i32 %t461, 0
    br i1 %t463, label %str_free_done125, label %str_rel_atomic126
str_rel_atomic126:
    %t464 = sub i64 %t454, 16
    %t465 = inttoptr i64 %t464 to ptr
    %t466 = load i64, ptr %t465, align 8
    %t467 = sub i64 %t466, 1
    store i64 %t467, ptr %t465, align 8
    %t469 = icmp sle i64 %t467, 0
    %t468 = zext i1 %t469 to i32
    %t470 = icmp ne i32 %t468, 0
    br i1 %t470, label %str_free123, label %str_free_skip124
str_free123:
    call void @nox_str_free_now(i64 %rt, i64 %t454)
    br label %str_free_done125
str_free_skip124:
    br label %str_free_done125
str_free_done125:
    br label %release_done122
release_skip121:
    br label %release_done122
release_done122:
    store i64 0, ptr %t13
    store i64 %t453, ptr %t13
    br label %if_end118
if_end118:
    %t471 = load i64, ptr %t1
    %t472 = load i64, ptr %t3
    %t473 = add i64 ptrtoint (ptr @str34 to i64), 16
    %t474 = load i64, ptr %t13
    %t475 = load i64, ptr %t5
    call void @nox_build_Build_declare(i64 %rt, i64 %t471, i64 %t472, i64 %t473, i64 %t474, i64 %t475)
    %t476 = sub i64 %rt, 48
    %t478 = inttoptr i64 %t476 to ptr
    %t479 = load i8, ptr %t478, !tbaa !8
    %t477 = zext i8 %t479 to i32
    %t480 = sub i64 %rt, 64
    %t482 = inttoptr i64 %t480 to ptr
    %t481 = load i64, ptr %t482, !tbaa !8
    %t483 = icmp ne i32 %t477, 0
    br i1 %t483, label %exc_slow127, label %exc_fast128
exc_fast128:
    %t485 = icmp ne i64 %t481, 0
    %t484 = zext i1 %t485 to i32
    br label %exc_done129
exc_slow127:
    %t486 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done129
exc_done129:
    %t487 = phi i32 [ %t484, %exc_fast128 ], [ %t486, %exc_slow127 ]
    %t488 = icmp ne i32 %t487, 0
    br i1 %t488, label %exc_propagate130, label %exc_continue131
exc_propagate130:
    %t489 = load i64, ptr %t11
    %t491 = icmp eq i64 %t489, 0
    %t490 = zext i1 %t491 to i32
    %t492 = icmp ne i32 %t490, 0
    br i1 %t492, label %release_skip133, label %release132
release132:
    %t493 = sub i64 %t489, 16
    %t495 = inttoptr i64 %t493 to ptr
    %t494 = load atomic i64, ptr %t495 monotonic, align 8
    %t497 = icmp sge i64 %t494, 536870912
    %t496 = zext i1 %t497 to i32
    %t498 = icmp ne i32 %t496, 0
    br i1 %t498, label %str_free_done137, label %str_rel_atomic138
str_rel_atomic138:
    %t499 = sub i64 %t489, 16
    %t500 = inttoptr i64 %t499 to ptr
    %t501 = load i64, ptr %t500, align 8
    %t502 = sub i64 %t501, 1
    store i64 %t502, ptr %t500, align 8
    %t504 = icmp sle i64 %t502, 0
    %t503 = zext i1 %t504 to i32
    %t505 = icmp ne i32 %t503, 0
    br i1 %t505, label %str_free135, label %str_free_skip136
str_free135:
    call void @nox_str_free_now(i64 %rt, i64 %t489)
    br label %str_free_done137
str_free_skip136:
    br label %str_free_done137
str_free_done137:
    br label %release_done134
release_skip133:
    br label %release_done134
release_done134:
    store i64 0, ptr %t11
    %t506 = load i64, ptr %t13
    %t508 = icmp eq i64 %t506, 0
    %t507 = zext i1 %t508 to i32
    %t509 = icmp ne i32 %t507, 0
    br i1 %t509, label %release_skip140, label %release139
release139:
    %t510 = sub i64 %t506, 16
    %t512 = inttoptr i64 %t510 to ptr
    %t511 = load atomic i64, ptr %t512 monotonic, align 8
    %t514 = icmp sge i64 %t511, 536870912
    %t513 = zext i1 %t514 to i32
    %t515 = icmp ne i32 %t513, 0
    br i1 %t515, label %str_free_done144, label %str_rel_atomic145
str_rel_atomic145:
    %t516 = sub i64 %t506, 16
    %t517 = inttoptr i64 %t516 to ptr
    %t518 = load i64, ptr %t517, align 8
    %t519 = sub i64 %t518, 1
    store i64 %t519, ptr %t517, align 8
    %t521 = icmp sle i64 %t519, 0
    %t520 = zext i1 %t521 to i32
    %t522 = icmp ne i32 %t520, 0
    br i1 %t522, label %str_free142, label %str_free_skip143
str_free142:
    call void @nox_str_free_now(i64 %rt, i64 %t506)
    br label %str_free_done144
str_free_skip143:
    br label %str_free_done144
str_free_done144:
    br label %release_done141
release_skip140:
    br label %release_done141
release_done141:
    store i64 0, ptr %t13
    ret i32 0
exc_continue131:
    %t523 = load i32, ptr %t9
    %t524 = load i64, ptr %t11
    %t526 = icmp eq i64 %t524, 0
    %t525 = zext i1 %t526 to i32
    %t527 = icmp ne i32 %t525, 0
    br i1 %t527, label %release_skip147, label %release146
release146:
    %t528 = sub i64 %t524, 16
    %t530 = inttoptr i64 %t528 to ptr
    %t529 = load atomic i64, ptr %t530 monotonic, align 8
    %t532 = icmp sge i64 %t529, 536870912
    %t531 = zext i1 %t532 to i32
    %t533 = icmp ne i32 %t531, 0
    br i1 %t533, label %str_free_done151, label %str_rel_atomic152
str_rel_atomic152:
    %t534 = sub i64 %t524, 16
    %t535 = inttoptr i64 %t534 to ptr
    %t536 = load i64, ptr %t535, align 8
    %t537 = sub i64 %t536, 1
    store i64 %t537, ptr %t535, align 8
    %t539 = icmp sle i64 %t537, 0
    %t538 = zext i1 %t539 to i32
    %t540 = icmp ne i32 %t538, 0
    br i1 %t540, label %str_free149, label %str_free_skip150
str_free149:
    call void @nox_str_free_now(i64 %rt, i64 %t524)
    br label %str_free_done151
str_free_skip150:
    br label %str_free_done151
str_free_done151:
    br label %release_done148
release_skip147:
    br label %release_done148
release_done148:
    store i64 0, ptr %t11
    %t541 = load i64, ptr %t13
    %t543 = icmp eq i64 %t541, 0
    %t542 = zext i1 %t543 to i32
    %t544 = icmp ne i32 %t542, 0
    br i1 %t544, label %release_skip154, label %release153
release153:
    %t545 = sub i64 %t541, 16
    %t547 = inttoptr i64 %t545 to ptr
    %t546 = load atomic i64, ptr %t547 monotonic, align 8
    %t549 = icmp sge i64 %t546, 536870912
    %t548 = zext i1 %t549 to i32
    %t550 = icmp ne i32 %t548, 0
    br i1 %t550, label %str_free_done158, label %str_rel_atomic159
str_rel_atomic159:
    %t551 = sub i64 %t541, 16
    %t552 = inttoptr i64 %t551 to ptr
    %t553 = load i64, ptr %t552, align 8
    %t554 = sub i64 %t553, 1
    store i64 %t554, ptr %t552, align 8
    %t556 = icmp sle i64 %t554, 0
    %t555 = zext i1 %t556 to i32
    %t557 = icmp ne i32 %t555, 0
    br i1 %t557, label %str_free156, label %str_free_skip157
str_free156:
    call void @nox_str_free_now(i64 %rt, i64 %t541)
    br label %str_free_done158
str_free_skip157:
    br label %str_free_done158
str_free_done158:
    br label %release_done155
release_skip154:
    br label %release_done155
release_done155:
    store i64 0, ptr %t13
    ret i32 %t523
after_return160:
    %t558 = load i64, ptr %t11
    %t560 = icmp eq i64 %t558, 0
    %t559 = zext i1 %t560 to i32
    %t561 = icmp ne i32 %t559, 0
    br i1 %t561, label %release_skip162, label %release161
release161:
    %t562 = sub i64 %t558, 16
    %t564 = inttoptr i64 %t562 to ptr
    %t563 = load atomic i64, ptr %t564 monotonic, align 8
    %t566 = icmp sge i64 %t563, 536870912
    %t565 = zext i1 %t566 to i32
    %t567 = icmp ne i32 %t565, 0
    br i1 %t567, label %str_free_done166, label %str_rel_atomic167
str_rel_atomic167:
    %t568 = sub i64 %t558, 16
    %t569 = inttoptr i64 %t568 to ptr
    %t570 = load i64, ptr %t569, align 8
    %t571 = sub i64 %t570, 1
    store i64 %t571, ptr %t569, align 8
    %t573 = icmp sle i64 %t571, 0
    %t572 = zext i1 %t573 to i32
    %t574 = icmp ne i32 %t572, 0
    br i1 %t574, label %str_free164, label %str_free_skip165
str_free164:
    call void @nox_str_free_now(i64 %rt, i64 %t558)
    br label %str_free_done166
str_free_skip165:
    br label %str_free_done166
str_free_done166:
    br label %release_done163
release_skip162:
    br label %release_done163
release_done163:
    store i64 0, ptr %t11
    %t575 = load i64, ptr %t13
    %t577 = icmp eq i64 %t575, 0
    %t576 = zext i1 %t577 to i32
    %t578 = icmp ne i32 %t576, 0
    br i1 %t578, label %release_skip169, label %release168
release168:
    %t579 = sub i64 %t575, 16
    %t581 = inttoptr i64 %t579 to ptr
    %t580 = load atomic i64, ptr %t581 monotonic, align 8
    %t583 = icmp sge i64 %t580, 536870912
    %t582 = zext i1 %t583 to i32
    %t584 = icmp ne i32 %t582, 0
    br i1 %t584, label %str_free_done173, label %str_rel_atomic174
str_rel_atomic174:
    %t585 = sub i64 %t575, 16
    %t586 = inttoptr i64 %t585 to ptr
    %t587 = load i64, ptr %t586, align 8
    %t588 = sub i64 %t587, 1
    store i64 %t588, ptr %t586, align 8
    %t590 = icmp sle i64 %t588, 0
    %t589 = zext i1 %t590 to i32
    %t591 = icmp ne i32 %t589, 0
    br i1 %t591, label %str_free171, label %str_free_skip172
str_free171:
    call void @nox_str_free_now(i64 %rt, i64 %t575)
    br label %str_free_done173
str_free_skip172:
    br label %str_free_done173
str_free_done173:
    br label %release_done170
release_skip169:
    br label %release_done170
release_done170:
    store i64 0, ptr %t13
    br label %fn_end175
fn_end175:
    ret i32 0
}
define i64 @nox_build_Build_option_str(i64 %rt, i64 %p_self, i64 %p_name, i64 %p_desc, i64 %p_default) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    store i64 0, ptr %t9
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    store i64 %p_desc, ptr %t5
    store i64 %p_default, ptr %t7
    %t10 = load i64, ptr %t7
    %t12 = icmp eq i64 %t10, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %retain_skip1, label %retain0
retain0:
    %t14 = sub i64 %t10, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %retain_done2, label %retain_bump3
retain_bump3:
    %t20 = inttoptr i64 %t14 to ptr
    %t21 = load i64, ptr %t20, align 8
    %t22 = add i64 %t21, 1
    store i64 %t22, ptr %t20, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t23 = load i64, ptr %t9
    %t25 = icmp eq i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %release_skip5, label %release4
release4:
    %t27 = sub i64 %t23, 16
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load atomic i64, ptr %t29 monotonic, align 8
    %t31 = icmp sge i64 %t28, 536870912
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %str_free_done9, label %str_rel_atomic10
str_rel_atomic10:
    %t33 = sub i64 %t23, 16
    %t34 = inttoptr i64 %t33 to ptr
    %t35 = load i64, ptr %t34, align 8
    %t36 = sub i64 %t35, 1
    store i64 %t36, ptr %t34, align 8
    %t38 = icmp sle i64 %t36, 0
    %t37 = zext i1 %t38 to i32
    %t39 = icmp ne i32 %t37, 0
    br i1 %t39, label %str_free7, label %str_free_skip8
str_free7:
    call void @nox_str_free_now(i64 %rt, i64 %t23)
    br label %str_free_done9
str_free_skip8:
    br label %str_free_done9
str_free_done9:
    br label %release_done6
release_skip5:
    br label %release_done6
release_done6:
    store i64 0, ptr %t9
    store i64 %t10, ptr %t9
    %t40 = load i64, ptr %t3
    %t41 = load i64, ptr %t1
    %t42 = add i64 %t41, 24
    %t44 = inttoptr i64 %t42 to ptr
    %t43 = load i64, ptr %t44
    %t46 = add i64 %t43, 106
    %t48 = inttoptr i64 %t46 to ptr
    %t49 = load i8, ptr %t48
    %t47 = zext i8 %t49 to i32
    %t50 = icmp ne i32 %t47, 0
    br i1 %t50, label %dict_slow13, label %dict_chk14
dict_chk14:
    %t52 = add i64 %t43, 56
    %t53 = inttoptr i64 %t52 to ptr
    %t51 = load i64, ptr %t53
    %t55 = add i64 %t43, 8
    %t56 = inttoptr i64 %t55 to ptr
    %t54 = load i64, ptr %t56
    %t58 = icmp ult i64 %t51, %t54
    %t57 = zext i1 %t58 to i32
    %t59 = icmp ne i32 %t57, 0
    br i1 %t59, label %dict_chk15, label %dict_slow13
dict_chk15:
    %t61 = inttoptr i64 %t43 to ptr
    %t60 = load i64, ptr %t61
    %t62 = shl i64 %t51, 4
    %t63 = add i64 %t60, %t62
    %t65 = inttoptr i64 %t63 to ptr
    %t64 = load i64, ptr %t65
    %t67 = icmp eq i64 %t64, %t40
    %t66 = zext i1 %t67 to i32
    %t68 = icmp ne i32 %t66, 0
    br i1 %t68, label %dict_hit12, label %dict_slow13
dict_hit12:
    br label %dict_done16
dict_slow13:
    %t69 = call i32 @nox_dict_contains(i64 %rt, i64 %t43, i32 1, i64 %t40)
    br label %dict_done16
dict_done16:
    %t45 = phi i32 [ 1, %dict_hit12 ], [ %t69, %dict_slow13 ]
    %t70 = icmp ne i32 %t45, 0
    br i1 %t70, label %if_then17, label %if_end11
if_then17:
    %t71 = load i64, ptr %t1
    %t72 = add i64 %t71, 24
    %t74 = inttoptr i64 %t72 to ptr
    %t73 = load i64, ptr %t74
    %t75 = load i64, ptr %t3
    %t77 = add i64 %t73, 106
    %t79 = inttoptr i64 %t77 to ptr
    %t80 = load i8, ptr %t79
    %t78 = zext i8 %t80 to i32
    %t81 = icmp ne i32 %t78, 0
    br i1 %t81, label %dict_slow19, label %dict_chk20
dict_chk20:
    %t83 = add i64 %t73, 56
    %t84 = inttoptr i64 %t83 to ptr
    %t82 = load i64, ptr %t84
    %t86 = add i64 %t73, 8
    %t87 = inttoptr i64 %t86 to ptr
    %t85 = load i64, ptr %t87
    %t89 = icmp ult i64 %t82, %t85
    %t88 = zext i1 %t89 to i32
    %t90 = icmp ne i32 %t88, 0
    br i1 %t90, label %dict_chk21, label %dict_slow19
dict_chk21:
    %t92 = inttoptr i64 %t73 to ptr
    %t91 = load i64, ptr %t92
    %t93 = shl i64 %t82, 4
    %t94 = add i64 %t91, %t93
    %t96 = inttoptr i64 %t94 to ptr
    %t95 = load i64, ptr %t96
    %t98 = icmp eq i64 %t95, %t75
    %t97 = zext i1 %t98 to i32
    %t99 = icmp ne i32 %t97, 0
    br i1 %t99, label %dict_hit18, label %dict_slow19
dict_hit18:
    br label %dict_done22
dict_slow19:
    %t100 = call i32 @nox_dict_contains(i64 %rt, i64 %t73, i32 1, i64 %t75)
    br label %dict_done22
dict_done22:
    %t76 = phi i32 [ 1, %dict_hit18 ], [ %t100, %dict_slow19 ]
    %t101 = icmp ne i32 %t76, 0
    br i1 %t101, label %dict_get_ok24, label %dict_get_err23
dict_get_err23:
    call void @__nox_braise_0(i64 %rt, i64 120)
    %t102 = load i64, ptr %t9
    %t104 = icmp eq i64 %t102, 0
    %t103 = zext i1 %t104 to i32
    %t105 = icmp ne i32 %t103, 0
    br i1 %t105, label %release_skip26, label %release25
release25:
    %t106 = sub i64 %t102, 16
    %t108 = inttoptr i64 %t106 to ptr
    %t107 = load atomic i64, ptr %t108 monotonic, align 8
    %t110 = icmp sge i64 %t107, 536870912
    %t109 = zext i1 %t110 to i32
    %t111 = icmp ne i32 %t109, 0
    br i1 %t111, label %str_free_done30, label %str_rel_atomic31
str_rel_atomic31:
    %t112 = sub i64 %t102, 16
    %t113 = inttoptr i64 %t112 to ptr
    %t114 = load i64, ptr %t113, align 8
    %t115 = sub i64 %t114, 1
    store i64 %t115, ptr %t113, align 8
    %t117 = icmp sle i64 %t115, 0
    %t116 = zext i1 %t117 to i32
    %t118 = icmp ne i32 %t116, 0
    br i1 %t118, label %str_free28, label %str_free_skip29
str_free28:
    call void @nox_str_free_now(i64 %rt, i64 %t102)
    br label %str_free_done30
str_free_skip29:
    br label %str_free_done30
str_free_done30:
    br label %release_done27
release_skip26:
    br label %release_done27
release_done27:
    store i64 0, ptr %t9
    ret i64 0
dict_get_ok24:
    %t120 = add i64 %t73, 106
    %t122 = inttoptr i64 %t120 to ptr
    %t123 = load i8, ptr %t122
    %t121 = zext i8 %t123 to i32
    %t124 = icmp ne i32 %t121, 0
    br i1 %t124, label %dict_slow33, label %dict_chk34
dict_chk34:
    %t126 = add i64 %t73, 56
    %t127 = inttoptr i64 %t126 to ptr
    %t125 = load i64, ptr %t127
    %t129 = add i64 %t73, 8
    %t130 = inttoptr i64 %t129 to ptr
    %t128 = load i64, ptr %t130
    %t132 = icmp ult i64 %t125, %t128
    %t131 = zext i1 %t132 to i32
    %t133 = icmp ne i32 %t131, 0
    br i1 %t133, label %dict_chk35, label %dict_slow33
dict_chk35:
    %t135 = inttoptr i64 %t73 to ptr
    %t134 = load i64, ptr %t135
    %t136 = shl i64 %t125, 4
    %t137 = add i64 %t134, %t136
    %t139 = inttoptr i64 %t137 to ptr
    %t138 = load i64, ptr %t139
    %t141 = icmp eq i64 %t138, %t75
    %t140 = zext i1 %t141 to i32
    %t142 = icmp ne i32 %t140, 0
    br i1 %t142, label %dict_hit32, label %dict_slow33
dict_hit32:
    %t143 = add i64 %t137, 8
    %t145 = inttoptr i64 %t143 to ptr
    %t144 = load i64, ptr %t145
    br label %dict_done36
dict_slow33:
    %t146 = call i64 @nox_dict_get(i64 %rt, i64 %t73, i32 1, i64 %t75)
    br label %dict_done36
dict_done36:
    %t119 = phi i64 [ %t144, %dict_hit32 ], [ %t146, %dict_slow33 ]
    %t148 = icmp eq i64 %t119, 0
    %t147 = zext i1 %t148 to i32
    %t149 = icmp ne i32 %t147, 0
    br i1 %t149, label %retain_skip38, label %retain37
retain37:
    %t150 = sub i64 %t119, 16
    %t152 = inttoptr i64 %t150 to ptr
    %t151 = load atomic i64, ptr %t152 monotonic, align 8
    %t154 = icmp sge i64 %t151, 536870912
    %t153 = zext i1 %t154 to i32
    %t155 = icmp ne i32 %t153, 0
    br i1 %t155, label %retain_done39, label %retain_bump40
retain_bump40:
    %t156 = inttoptr i64 %t150 to ptr
    %t157 = load i64, ptr %t156, align 8
    %t158 = add i64 %t157, 1
    store i64 %t158, ptr %t156, align 8
    br label %retain_done39
retain_skip38:
    br label %retain_done39
retain_done39:
    %t159 = load i64, ptr %t9
    %t161 = icmp eq i64 %t159, 0
    %t160 = zext i1 %t161 to i32
    %t162 = icmp ne i32 %t160, 0
    br i1 %t162, label %release_skip42, label %release41
release41:
    %t163 = sub i64 %t159, 16
    %t165 = inttoptr i64 %t163 to ptr
    %t164 = load atomic i64, ptr %t165 monotonic, align 8
    %t167 = icmp sge i64 %t164, 536870912
    %t166 = zext i1 %t167 to i32
    %t168 = icmp ne i32 %t166, 0
    br i1 %t168, label %str_free_done46, label %str_rel_atomic47
str_rel_atomic47:
    %t169 = sub i64 %t159, 16
    %t170 = inttoptr i64 %t169 to ptr
    %t171 = load i64, ptr %t170, align 8
    %t172 = sub i64 %t171, 1
    store i64 %t172, ptr %t170, align 8
    %t174 = icmp sle i64 %t172, 0
    %t173 = zext i1 %t174 to i32
    %t175 = icmp ne i32 %t173, 0
    br i1 %t175, label %str_free44, label %str_free_skip45
str_free44:
    call void @nox_str_free_now(i64 %rt, i64 %t159)
    br label %str_free_done46
str_free_skip45:
    br label %str_free_done46
str_free_done46:
    br label %release_done43
release_skip42:
    br label %release_done43
release_done43:
    store i64 0, ptr %t9
    store i64 %t119, ptr %t9
    br label %if_end11
if_end11:
    %t176 = load i64, ptr %t1
    %t177 = load i64, ptr %t3
    %t178 = add i64 ptrtoint (ptr @str35 to i64), 16
    %t179 = load i64, ptr %t9
    %t180 = load i64, ptr %t5
    call void @nox_build_Build_declare(i64 %rt, i64 %t176, i64 %t177, i64 %t178, i64 %t179, i64 %t180)
    %t181 = sub i64 %rt, 48
    %t183 = inttoptr i64 %t181 to ptr
    %t184 = load i8, ptr %t183, !tbaa !8
    %t182 = zext i8 %t184 to i32
    %t185 = sub i64 %rt, 64
    %t187 = inttoptr i64 %t185 to ptr
    %t186 = load i64, ptr %t187, !tbaa !8
    %t188 = icmp ne i32 %t182, 0
    br i1 %t188, label %exc_slow48, label %exc_fast49
exc_fast49:
    %t190 = icmp ne i64 %t186, 0
    %t189 = zext i1 %t190 to i32
    br label %exc_done50
exc_slow48:
    %t191 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done50
exc_done50:
    %t192 = phi i32 [ %t189, %exc_fast49 ], [ %t191, %exc_slow48 ]
    %t193 = icmp ne i32 %t192, 0
    br i1 %t193, label %exc_propagate51, label %exc_continue52
exc_propagate51:
    %t194 = load i64, ptr %t9
    %t196 = icmp eq i64 %t194, 0
    %t195 = zext i1 %t196 to i32
    %t197 = icmp ne i32 %t195, 0
    br i1 %t197, label %release_skip54, label %release53
release53:
    %t198 = sub i64 %t194, 16
    %t200 = inttoptr i64 %t198 to ptr
    %t199 = load atomic i64, ptr %t200 monotonic, align 8
    %t202 = icmp sge i64 %t199, 536870912
    %t201 = zext i1 %t202 to i32
    %t203 = icmp ne i32 %t201, 0
    br i1 %t203, label %str_free_done58, label %str_rel_atomic59
str_rel_atomic59:
    %t204 = sub i64 %t194, 16
    %t205 = inttoptr i64 %t204 to ptr
    %t206 = load i64, ptr %t205, align 8
    %t207 = sub i64 %t206, 1
    store i64 %t207, ptr %t205, align 8
    %t209 = icmp sle i64 %t207, 0
    %t208 = zext i1 %t209 to i32
    %t210 = icmp ne i32 %t208, 0
    br i1 %t210, label %str_free56, label %str_free_skip57
str_free56:
    call void @nox_str_free_now(i64 %rt, i64 %t194)
    br label %str_free_done58
str_free_skip57:
    br label %str_free_done58
str_free_done58:
    br label %release_done55
release_skip54:
    br label %release_done55
release_done55:
    store i64 0, ptr %t9
    ret i64 0
exc_continue52:
    %t211 = load i64, ptr %t9
    ret i64 %t211
after_return60:
    %t212 = load i64, ptr %t9
    %t214 = icmp eq i64 %t212, 0
    %t213 = zext i1 %t214 to i32
    %t215 = icmp ne i32 %t213, 0
    br i1 %t215, label %release_skip62, label %release61
release61:
    %t216 = sub i64 %t212, 16
    %t218 = inttoptr i64 %t216 to ptr
    %t217 = load atomic i64, ptr %t218 monotonic, align 8
    %t220 = icmp sge i64 %t217, 536870912
    %t219 = zext i1 %t220 to i32
    %t221 = icmp ne i32 %t219, 0
    br i1 %t221, label %str_free_done66, label %str_rel_atomic67
str_rel_atomic67:
    %t222 = sub i64 %t212, 16
    %t223 = inttoptr i64 %t222 to ptr
    %t224 = load i64, ptr %t223, align 8
    %t225 = sub i64 %t224, 1
    store i64 %t225, ptr %t223, align 8
    %t227 = icmp sle i64 %t225, 0
    %t226 = zext i1 %t227 to i32
    %t228 = icmp ne i32 %t226, 0
    br i1 %t228, label %str_free64, label %str_free_skip65
str_free64:
    call void @nox_str_free_now(i64 %rt, i64 %t212)
    br label %str_free_done66
str_free_skip65:
    br label %str_free_done66
str_free_done66:
    br label %release_done63
release_skip62:
    br label %release_done63
release_done63:
    store i64 0, ptr %t9
    br label %fn_end68
fn_end68:
    ret i64 0
}
define i64 @nox_build_Build_standard_target(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = add i64 ptrtoint (ptr @str36 to i64), 16
    %t4 = add i64 ptrtoint (ptr @str37 to i64), 16
    %t5 = add i64 ptrtoint (ptr @str38 to i64), 16
    %t6 = call i64 @nox_build_Build_option_str(i64 %rt, i64 %t2, i64 %t3, i64 %t4, i64 %t5)
    %t7 = sub i64 %rt, 48
    %t9 = inttoptr i64 %t7 to ptr
    %t10 = load i8, ptr %t9, !tbaa !8
    %t8 = zext i8 %t10 to i32
    %t11 = sub i64 %rt, 64
    %t13 = inttoptr i64 %t11 to ptr
    %t12 = load i64, ptr %t13, !tbaa !8
    %t14 = icmp ne i32 %t8, 0
    br i1 %t14, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t16 = icmp ne i64 %t12, 0
    %t15 = zext i1 %t16 to i32
    br label %exc_done2
exc_slow0:
    %t17 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t18 = phi i32 [ %t15, %exc_fast1 ], [ %t17, %exc_slow0 ]
    %t19 = icmp ne i32 %t18, 0
    br i1 %t19, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    ret i64 0
exc_continue4:
    ret i64 %t6
after_return5:
    br label %fn_end6
fn_end6:
    ret i64 0
}
define i64 @nox_build_Build_standard_optimize(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t59 = alloca [8 x i8], align 8
    %t122 = alloca [8 x i8], align 8
    %t170 = alloca [48 x i8], align 8
    %t196 = alloca [8 x i8], align 8
    store i64 0, ptr %t3
    store i64 %p_self, ptr %t1
    %t4 = load i64, ptr %t1
    %t5 = add i64 ptrtoint (ptr @str39 to i64), 16
    %t6 = add i64 ptrtoint (ptr @str40 to i64), 16
    %t7 = add i64 ptrtoint (ptr @str41 to i64), 16
    %t8 = call i64 @nox_build_Build_option_str(i64 %rt, i64 %t4, i64 %t5, i64 %t6, i64 %t7)
    %t9 = sub i64 %rt, 48
    %t11 = inttoptr i64 %t9 to ptr
    %t12 = load i8, ptr %t11, !tbaa !8
    %t10 = zext i8 %t12 to i32
    %t13 = sub i64 %rt, 64
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load i64, ptr %t15, !tbaa !8
    %t16 = icmp ne i32 %t10, 0
    br i1 %t16, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t18 = icmp ne i64 %t14, 0
    %t17 = zext i1 %t18 to i32
    br label %exc_done2
exc_slow0:
    %t19 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t20 = phi i32 [ %t17, %exc_fast1 ], [ %t19, %exc_slow0 ]
    %t21 = icmp ne i32 %t20, 0
    br i1 %t21, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    %t22 = load i64, ptr %t3
    %t24 = icmp eq i64 %t22, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %release_skip6, label %release5
release5:
    %t26 = sub i64 %t22, 16
    %t28 = inttoptr i64 %t26 to ptr
    %t27 = load atomic i64, ptr %t28 monotonic, align 8
    %t30 = icmp sge i64 %t27, 536870912
    %t29 = zext i1 %t30 to i32
    %t31 = icmp ne i32 %t29, 0
    br i1 %t31, label %str_free_done10, label %str_rel_atomic11
str_rel_atomic11:
    %t32 = sub i64 %t22, 16
    %t33 = inttoptr i64 %t32 to ptr
    %t34 = load i64, ptr %t33, align 8
    %t35 = sub i64 %t34, 1
    store i64 %t35, ptr %t33, align 8
    %t37 = icmp sle i64 %t35, 0
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %str_free8, label %str_free_skip9
str_free8:
    call void @nox_str_free_now(i64 %rt, i64 %t22)
    br label %str_free_done10
str_free_skip9:
    br label %str_free_done10
str_free_done10:
    br label %release_done7
release_skip6:
    br label %release_done7
release_done7:
    store i64 0, ptr %t3
    ret i64 0
exc_continue4:
    %t39 = load i64, ptr %t3
    %t41 = icmp eq i64 %t39, 0
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %release_skip13, label %release12
release12:
    %t43 = sub i64 %t39, 16
    %t45 = inttoptr i64 %t43 to ptr
    %t44 = load atomic i64, ptr %t45 monotonic, align 8
    %t47 = icmp sge i64 %t44, 536870912
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %str_free_done17, label %str_rel_atomic18
str_rel_atomic18:
    %t49 = sub i64 %t39, 16
    %t50 = inttoptr i64 %t49 to ptr
    %t51 = load i64, ptr %t50, align 8
    %t52 = sub i64 %t51, 1
    store i64 %t52, ptr %t50, align 8
    %t54 = icmp sle i64 %t52, 0
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %str_free15, label %str_free_skip16
str_free15:
    call void @nox_str_free_now(i64 %rt, i64 %t39)
    br label %str_free_done17
str_free_skip16:
    br label %str_free_done17
str_free_done17:
    br label %release_done14
release_skip13:
    br label %release_done14
release_done14:
    store i64 0, ptr %t3
    store i64 %t8, ptr %t3
    %t56 = load i64, ptr %t3
    %t57 = add i64 ptrtoint (ptr @str42 to i64), 16
    %t61 = inttoptr i64 %t56 to ptr
    %t62 = load i8, ptr %t61
    %t60 = zext i8 %t62 to i32
    %t64 = icmp ne i32 %t60, 114
    %t63 = zext i1 %t64 to i32
    %t65 = icmp ne i32 %t63, 0
    br i1 %t65, label %streq_false21, label %streq_next23
streq_next23:
    %t66 = add i64 %t56, 1
    %t68 = inttoptr i64 %t66 to ptr
    %t69 = load i8, ptr %t68
    %t67 = zext i8 %t69 to i32
    %t71 = icmp ne i32 %t67, 101
    %t70 = zext i1 %t71 to i32
    %t72 = icmp ne i32 %t70, 0
    br i1 %t72, label %streq_false21, label %streq_next24
streq_next24:
    %t73 = add i64 %t56, 2
    %t75 = inttoptr i64 %t73 to ptr
    %t76 = load i8, ptr %t75
    %t74 = zext i8 %t76 to i32
    %t78 = icmp ne i32 %t74, 108
    %t77 = zext i1 %t78 to i32
    %t79 = icmp ne i32 %t77, 0
    br i1 %t79, label %streq_false21, label %streq_next25
streq_next25:
    %t80 = add i64 %t56, 3
    %t82 = inttoptr i64 %t80 to ptr
    %t83 = load i8, ptr %t82
    %t81 = zext i8 %t83 to i32
    %t85 = icmp ne i32 %t81, 101
    %t84 = zext i1 %t85 to i32
    %t86 = icmp ne i32 %t84, 0
    br i1 %t86, label %streq_false21, label %streq_next26
streq_next26:
    %t87 = add i64 %t56, 4
    %t89 = inttoptr i64 %t87 to ptr
    %t90 = load i8, ptr %t89
    %t88 = zext i8 %t90 to i32
    %t92 = icmp ne i32 %t88, 97
    %t91 = zext i1 %t92 to i32
    %t93 = icmp ne i32 %t91, 0
    br i1 %t93, label %streq_false21, label %streq_next27
streq_next27:
    %t94 = add i64 %t56, 5
    %t96 = inttoptr i64 %t94 to ptr
    %t97 = load i8, ptr %t96
    %t95 = zext i8 %t97 to i32
    %t99 = icmp ne i32 %t95, 115
    %t98 = zext i1 %t99 to i32
    %t100 = icmp ne i32 %t98, 0
    br i1 %t100, label %streq_false21, label %streq_next28
streq_next28:
    %t101 = add i64 %t56, 6
    %t103 = inttoptr i64 %t101 to ptr
    %t104 = load i8, ptr %t103
    %t102 = zext i8 %t104 to i32
    %t106 = icmp ne i32 %t102, 101
    %t105 = zext i1 %t106 to i32
    %t107 = icmp ne i32 %t105, 0
    br i1 %t107, label %streq_false21, label %streq_next29
streq_next29:
    %t108 = sub i64 %t56, 8
    %t110 = inttoptr i64 %t108 to ptr
    %t109 = load i64, ptr %t110
    %t111 = and i64 %t109, 4503599627370495
    %t113 = icmp eq i64 %t111, 7
    %t112 = zext i1 %t113 to i32
    %t114 = icmp ne i32 %t112, 0
    br i1 %t114, label %streq_true20, label %streq_false21
streq_true20:
    store i64 1, ptr %t59
    br label %streq_join22
streq_false21:
    store i64 0, ptr %t59
    br label %streq_join22
streq_join22:
    %t115 = load i64, ptr %t59
    %t117 = icmp eq i64 %t115, 0
    %t116 = zext i1 %t117 to i32
    %t118 = icmp ne i32 %t116, 0
    br i1 %t118, label %logic_rhs30, label %logic_short31
logic_short31:
    br label %logic_done32
logic_rhs30:
    %t119 = load i64, ptr %t3
    %t120 = add i64 ptrtoint (ptr @str43 to i64), 16
    %t124 = inttoptr i64 %t119 to ptr
    %t125 = load i8, ptr %t124
    %t123 = zext i8 %t125 to i32
    %t127 = icmp ne i32 %t123, 100
    %t126 = zext i1 %t127 to i32
    %t128 = icmp ne i32 %t126, 0
    br i1 %t128, label %streq_false34, label %streq_next36
streq_next36:
    %t129 = add i64 %t119, 1
    %t131 = inttoptr i64 %t129 to ptr
    %t132 = load i8, ptr %t131
    %t130 = zext i8 %t132 to i32
    %t134 = icmp ne i32 %t130, 101
    %t133 = zext i1 %t134 to i32
    %t135 = icmp ne i32 %t133, 0
    br i1 %t135, label %streq_false34, label %streq_next37
streq_next37:
    %t136 = add i64 %t119, 2
    %t138 = inttoptr i64 %t136 to ptr
    %t139 = load i8, ptr %t138
    %t137 = zext i8 %t139 to i32
    %t141 = icmp ne i32 %t137, 98
    %t140 = zext i1 %t141 to i32
    %t142 = icmp ne i32 %t140, 0
    br i1 %t142, label %streq_false34, label %streq_next38
streq_next38:
    %t143 = add i64 %t119, 3
    %t145 = inttoptr i64 %t143 to ptr
    %t146 = load i8, ptr %t145
    %t144 = zext i8 %t146 to i32
    %t148 = icmp ne i32 %t144, 117
    %t147 = zext i1 %t148 to i32
    %t149 = icmp ne i32 %t147, 0
    br i1 %t149, label %streq_false34, label %streq_next39
streq_next39:
    %t150 = add i64 %t119, 4
    %t152 = inttoptr i64 %t150 to ptr
    %t153 = load i8, ptr %t152
    %t151 = zext i8 %t153 to i32
    %t155 = icmp ne i32 %t151, 103
    %t154 = zext i1 %t155 to i32
    %t156 = icmp ne i32 %t154, 0
    br i1 %t156, label %streq_false34, label %streq_next40
streq_next40:
    %t157 = sub i64 %t119, 8
    %t159 = inttoptr i64 %t157 to ptr
    %t158 = load i64, ptr %t159
    %t160 = and i64 %t158, 4503599627370495
    %t162 = icmp eq i64 %t160, 5
    %t161 = zext i1 %t162 to i32
    %t163 = icmp ne i32 %t161, 0
    br i1 %t163, label %streq_true33, label %streq_false34
streq_true33:
    store i64 1, ptr %t122
    br label %streq_join35
streq_false34:
    store i64 0, ptr %t122
    br label %streq_join35
streq_join35:
    %t164 = load i64, ptr %t122
    %t166 = icmp eq i64 %t164, 0
    %t165 = zext i1 %t166 to i32
    br label %logic_done32
logic_done32:
    %t167 = phi i32 [ 0, %logic_short31 ], [ %t165, %streq_join35 ]
    %t168 = icmp ne i32 %t167, 0
    br i1 %t168, label %if_then41, label %if_end19
if_then41:
    %t171 = add i64 ptrtoint (ptr @str44 to i64), 16
    %t173 = ptrtoint ptr %t170 to i64
    %t172 = add i64 %t173, 0
    %t174 = inttoptr i64 %t172 to ptr
    store i64 0, ptr %t174
    %t176 = ptrtoint ptr %t170 to i64
    %t175 = add i64 %t176, 8
    %t177 = inttoptr i64 %t175 to ptr
    store i64 %t171, ptr %t177
    %t178 = load i64, ptr %t3
    %t180 = ptrtoint ptr %t170 to i64
    %t179 = add i64 %t180, 16
    %t181 = inttoptr i64 %t179 to ptr
    store i64 0, ptr %t181
    %t183 = ptrtoint ptr %t170 to i64
    %t182 = add i64 %t183, 24
    %t184 = inttoptr i64 %t182 to ptr
    store i64 %t178, ptr %t184
    %t185 = add i64 ptrtoint (ptr @str45 to i64), 16
    %t187 = ptrtoint ptr %t170 to i64
    %t186 = add i64 %t187, 32
    %t188 = inttoptr i64 %t186 to ptr
    store i64 0, ptr %t188
    %t190 = ptrtoint ptr %t170 to i64
    %t189 = add i64 %t190, 40
    %t191 = inttoptr i64 %t189 to ptr
    store i64 %t185, ptr %t191
    %t193 = ptrtoint ptr %t170 to i64
    %t192 = call i64 @nox_str_concat_n(i64 %rt, i64 %t193, i64 3)
    %t197 = sub i64 %rt, 24
    %t199 = inttoptr i64 %t197 to ptr
    %t198 = load i64, ptr %t199
    %t201 = icmp eq i64 %t198, 0
    %t200 = zext i1 %t201 to i32
    %t202 = icmp ne i32 %t200, 0
    br i1 %t202, label %calloc_slow42, label %calloc_chk43
calloc_chk43:
    %t203 = sub i64 %rt, 32
    %t205 = inttoptr i64 %t203 to ptr
    %t204 = load i64, ptr %t205
    %t206 = add i64 %t204, 16
    %t208 = inttoptr i64 %t206 to ptr
    %t207 = load i64, ptr %t208
    %t210 = icmp ne i64 %t207, 0
    %t209 = zext i1 %t210 to i32
    %t211 = icmp ne i32 %t209, 0
    br i1 %t211, label %calloc_pop44, label %calloc_slow42
calloc_pop44:
    %t213 = inttoptr i64 %t207 to ptr
    %t212 = load i64, ptr %t213
    %t214 = inttoptr i64 %t206 to ptr
    store i64 %t212, ptr %t214
    %t215 = inttoptr i64 %t207 to ptr
    store i64 1, ptr %t215
    %t216 = add i64 %t207, 8
    store i64 %t216, ptr %t196
    br label %calloc_done45
calloc_slow42:
    %t217 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t217, ptr %t196
    br label %calloc_done45
calloc_done45:
    %t218 = load i64, ptr %t196
    %t219 = inttoptr i64 %t218 to ptr
    store i64 8, ptr %t219
    %t220 = add i64 %t218, 8
    %t221 = inttoptr i64 %t220 to ptr
    store i64 ptrtoint (ptr @nox_build_BuildError_vtable to i64), ptr %t221
    %t222 = add i64 %t218, 16
    %t223 = inttoptr i64 %t222 to ptr
    store i64 0, ptr %t223
    %t224 = add i64 %t218, 24
    %t225 = inttoptr i64 %t224 to ptr
    store i64 0, ptr %t225
    %t226 = add i64 %t218, 32
    %t227 = inttoptr i64 %t226 to ptr
    store i64 0, ptr %t227
    call void @Exception___init___c(i64 %rt, i64 %t218, i64 %t192)
    %t228 = call i32 @nox_exception_pending(i64 %rt)
    %t229 = icmp ne i32 %t228, 0
    br i1 %t229, label %ctor_init_failed46, label %ctor_init_cont47
ctor_init_failed46:
    %t231 = icmp eq i64 %t218, 0
    %t230 = zext i1 %t231 to i32
    %t232 = icmp ne i32 %t230, 0
    br i1 %t232, label %release_skip49, label %release48
release48:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t218)
    br label %release_done50
release_skip49:
    br label %release_done50
release_done50:
    br label %ctor_init_cont47
ctor_init_cont47:
    %t233 = sub i64 %rt, 48
    %t235 = inttoptr i64 %t233 to ptr
    %t236 = load i8, ptr %t235, !tbaa !8
    %t234 = zext i8 %t236 to i32
    %t237 = sub i64 %rt, 64
    %t239 = inttoptr i64 %t237 to ptr
    %t238 = load i64, ptr %t239, !tbaa !8
    %t240 = icmp ne i32 %t234, 0
    br i1 %t240, label %exc_slow51, label %exc_fast52
exc_fast52:
    %t242 = icmp ne i64 %t238, 0
    %t241 = zext i1 %t242 to i32
    br label %exc_done53
exc_slow51:
    %t243 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done53
exc_done53:
    %t244 = phi i32 [ %t241, %exc_fast52 ], [ %t243, %exc_slow51 ]
    %t245 = icmp ne i32 %t244, 0
    br i1 %t245, label %exc_propagate54, label %exc_continue55
exc_propagate54:
    %t246 = load i64, ptr %t3
    %t248 = icmp eq i64 %t246, 0
    %t247 = zext i1 %t248 to i32
    %t249 = icmp ne i32 %t247, 0
    br i1 %t249, label %release_skip57, label %release56
release56:
    %t250 = sub i64 %t246, 16
    %t252 = inttoptr i64 %t250 to ptr
    %t251 = load atomic i64, ptr %t252 monotonic, align 8
    %t254 = icmp sge i64 %t251, 536870912
    %t253 = zext i1 %t254 to i32
    %t255 = icmp ne i32 %t253, 0
    br i1 %t255, label %str_free_done61, label %str_rel_atomic62
str_rel_atomic62:
    %t256 = sub i64 %t246, 16
    %t257 = inttoptr i64 %t256 to ptr
    %t258 = load i64, ptr %t257, align 8
    %t259 = sub i64 %t258, 1
    store i64 %t259, ptr %t257, align 8
    %t261 = icmp sle i64 %t259, 0
    %t260 = zext i1 %t261 to i32
    %t262 = icmp ne i32 %t260, 0
    br i1 %t262, label %str_free59, label %str_free_skip60
str_free59:
    call void @nox_str_free_now(i64 %rt, i64 %t246)
    br label %str_free_done61
str_free_skip60:
    br label %str_free_done61
str_free_done61:
    br label %release_done58
release_skip57:
    br label %release_done58
release_done58:
    store i64 0, ptr %t3
    ret i64 0
exc_continue55:
    %t263 = add i64 %t218, 24
    %t264 = inttoptr i64 %t263 to ptr
    store i64 132, ptr %t264
    call void @nox_raise(i64 %rt, i64 %t218, i64 132)
    %t265 = sub i64 %rt, 48
    %t267 = inttoptr i64 %t265 to ptr
    %t268 = load i8, ptr %t267, !tbaa !8
    %t266 = zext i8 %t268 to i32
    %t269 = sub i64 %rt, 64
    %t271 = inttoptr i64 %t269 to ptr
    %t270 = load i64, ptr %t271, !tbaa !8
    %t272 = icmp ne i32 %t266, 0
    br i1 %t272, label %exc_slow63, label %exc_fast64
exc_fast64:
    %t274 = icmp ne i64 %t270, 0
    %t273 = zext i1 %t274 to i32
    br label %exc_done65
exc_slow63:
    %t275 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done65
exc_done65:
    %t276 = phi i32 [ %t273, %exc_fast64 ], [ %t275, %exc_slow63 ]
    %t277 = icmp ne i32 %t276, 0
    br i1 %t277, label %exc_propagate66, label %exc_continue67
exc_propagate66:
    %t278 = load i64, ptr %t3
    %t280 = icmp eq i64 %t278, 0
    %t279 = zext i1 %t280 to i32
    %t281 = icmp ne i32 %t279, 0
    br i1 %t281, label %release_skip69, label %release68
release68:
    %t282 = sub i64 %t278, 16
    %t284 = inttoptr i64 %t282 to ptr
    %t283 = load atomic i64, ptr %t284 monotonic, align 8
    %t286 = icmp sge i64 %t283, 536870912
    %t285 = zext i1 %t286 to i32
    %t287 = icmp ne i32 %t285, 0
    br i1 %t287, label %str_free_done73, label %str_rel_atomic74
str_rel_atomic74:
    %t288 = sub i64 %t278, 16
    %t289 = inttoptr i64 %t288 to ptr
    %t290 = load i64, ptr %t289, align 8
    %t291 = sub i64 %t290, 1
    store i64 %t291, ptr %t289, align 8
    %t293 = icmp sle i64 %t291, 0
    %t292 = zext i1 %t293 to i32
    %t294 = icmp ne i32 %t292, 0
    br i1 %t294, label %str_free71, label %str_free_skip72
str_free71:
    call void @nox_str_free_now(i64 %rt, i64 %t278)
    br label %str_free_done73
str_free_skip72:
    br label %str_free_done73
str_free_done73:
    br label %release_done70
release_skip69:
    br label %release_done70
release_done70:
    store i64 0, ptr %t3
    ret i64 0
exc_continue67:
    br label %if_end19
if_end19:
    %t295 = load i64, ptr %t3
    ret i64 %t295
after_return75:
    %t296 = load i64, ptr %t3
    %t298 = icmp eq i64 %t296, 0
    %t297 = zext i1 %t298 to i32
    %t299 = icmp ne i32 %t297, 0
    br i1 %t299, label %release_skip77, label %release76
release76:
    %t300 = sub i64 %t296, 16
    %t302 = inttoptr i64 %t300 to ptr
    %t301 = load atomic i64, ptr %t302 monotonic, align 8
    %t304 = icmp sge i64 %t301, 536870912
    %t303 = zext i1 %t304 to i32
    %t305 = icmp ne i32 %t303, 0
    br i1 %t305, label %str_free_done81, label %str_rel_atomic82
str_rel_atomic82:
    %t306 = sub i64 %t296, 16
    %t307 = inttoptr i64 %t306 to ptr
    %t308 = load i64, ptr %t307, align 8
    %t309 = sub i64 %t308, 1
    store i64 %t309, ptr %t307, align 8
    %t311 = icmp sle i64 %t309, 0
    %t310 = zext i1 %t311 to i32
    %t312 = icmp ne i32 %t310, 0
    br i1 %t312, label %str_free79, label %str_free_skip80
str_free79:
    call void @nox_str_free_now(i64 %rt, i64 %t296)
    br label %str_free_done81
str_free_skip80:
    br label %str_free_done81
str_free_done81:
    br label %release_done78
release_skip77:
    br label %release_done78
release_done78:
    store i64 0, ptr %t3
    br label %fn_end83
fn_end83:
    ret i64 0
}
define i64 @nox_build_Build_host_target(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = add i64 %t2, 56
    %t5 = inttoptr i64 %t3 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t4, 0
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %retain_skip1, label %retain0
retain0:
    %t9 = sub i64 %t4, 16
    %t11 = inttoptr i64 %t9 to ptr
    %t10 = load atomic i64, ptr %t11 monotonic, align 8
    %t13 = icmp sge i64 %t10, 536870912
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %retain_done2, label %retain_bump3
retain_bump3:
    %t15 = inttoptr i64 %t9 to ptr
    %t16 = load i64, ptr %t15, align 8
    %t17 = add i64 %t16, 1
    store i64 %t17, ptr %t15, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    ret i64 %t4
after_return4:
    br label %fn_end5
fn_end5:
    ret i64 0
}
define i64 @nox_build_Build_abi_hash(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = add i64 %t2, 64
    %t5 = inttoptr i64 %t3 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t4, 0
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %retain_skip1, label %retain0
retain0:
    %t9 = sub i64 %t4, 16
    %t11 = inttoptr i64 %t9 to ptr
    %t10 = load atomic i64, ptr %t11 monotonic, align 8
    %t13 = icmp sge i64 %t10, 536870912
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %retain_done2, label %retain_bump3
retain_bump3:
    %t15 = inttoptr i64 %t9 to ptr
    %t16 = load i64, ptr %t15, align 8
    %t17 = add i64 %t16, 1
    store i64 %t17, ptr %t15, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    ret i64 %t4
after_return4:
    br label %fn_end5
fn_end5:
    ret i64 0
}
define i64 @nox_build_Build_package_version(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = add i64 %t2, 72
    %t5 = inttoptr i64 %t3 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t4, 0
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %retain_skip1, label %retain0
retain0:
    %t9 = sub i64 %t4, 16
    %t11 = inttoptr i64 %t9 to ptr
    %t10 = load atomic i64, ptr %t11 monotonic, align 8
    %t13 = icmp sge i64 %t10, 536870912
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %retain_done2, label %retain_bump3
retain_bump3:
    %t15 = inttoptr i64 %t9 to ptr
    %t16 = load i64, ptr %t15, align 8
    %t17 = add i64 %t16, 1
    store i64 %t17, ptr %t15, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    ret i64 %t4
after_return4:
    br label %fn_end5
fn_end5:
    ret i64 0
}
define i64 @nox_build_Build_module(i64 %rt, i64 %p_self, i64 %p_name) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t48 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = load i64, ptr %t1
    %t6 = add i64 ptrtoint (ptr @str46 to i64), 16
    %t7 = load i64, ptr %t3
    %t9 = icmp eq i64 %t7, 0
    %t8 = zext i1 %t9 to i32
    %t10 = icmp ne i32 %t8, 0
    br i1 %t10, label %retain_skip1, label %retain0
retain0:
    %t11 = sub i64 %t7, 16
    %t13 = inttoptr i64 %t11 to ptr
    %t12 = load atomic i64, ptr %t13 monotonic, align 8
    %t15 = icmp sge i64 %t12, 536870912
    %t14 = zext i1 %t15 to i32
    %t16 = icmp ne i32 %t14, 0
    br i1 %t16, label %retain_done2, label %retain_bump3
retain_bump3:
    %t17 = inttoptr i64 %t11 to ptr
    %t18 = load i64, ptr %t17, align 8
    %t19 = add i64 %t18, 1
    store i64 %t19, ptr %t17, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t20 = call i64 @nox_rc_alloc(i64 %rt, i64 32)
    %t21 = inttoptr i64 %t20 to ptr
    store i64 1, ptr %t21
    %t22 = add i64 %t20, 8
    %t23 = inttoptr i64 %t22 to ptr
    store i64 1, ptr %t23
    %t24 = add i64 %t20, 24
    %t25 = add i64 %t20, 16
    %t26 = inttoptr i64 %t25 to ptr
    store i64 %t24, ptr %t26
    %t27 = add i64 %t20, 24
    %t28 = inttoptr i64 %t27 to ptr
    store i64 %t7, ptr %t28
    %t29 = call i64 @nox_build_Build_node(i64 %rt, i64 %t5, i64 %t6, i64 %t20)
    %t31 = icmp eq i64 %t20, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %release_skip5, label %release4
release4:
    call void @List_str_release(i64 %rt, i64 %t20)
    br label %release_done6
release_skip5:
    br label %release_done6
release_done6:
    %t33 = sub i64 %rt, 48
    %t35 = inttoptr i64 %t33 to ptr
    %t36 = load i8, ptr %t35, !tbaa !8
    %t34 = zext i8 %t36 to i32
    %t37 = sub i64 %rt, 64
    %t39 = inttoptr i64 %t37 to ptr
    %t38 = load i64, ptr %t39, !tbaa !8
    %t40 = icmp ne i32 %t34, 0
    br i1 %t40, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t42 = icmp ne i64 %t38, 0
    %t41 = zext i1 %t42 to i32
    br label %exc_done9
exc_slow7:
    %t43 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t44 = phi i32 [ %t41, %exc_fast8 ], [ %t43, %exc_slow7 ]
    %t45 = icmp ne i32 %t44, 0
    br i1 %t45, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret i64 0
exc_continue11:
    %t49 = sub i64 %rt, 24
    %t51 = inttoptr i64 %t49 to ptr
    %t50 = load i64, ptr %t51
    %t53 = icmp eq i64 %t50, 0
    %t52 = zext i1 %t53 to i32
    %t54 = icmp ne i32 %t52, 0
    br i1 %t54, label %calloc_slow12, label %calloc_chk13
calloc_chk13:
    %t55 = sub i64 %rt, 32
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57
    %t58 = add i64 %t56, 8
    %t60 = inttoptr i64 %t58 to ptr
    %t59 = load i64, ptr %t60
    %t62 = icmp ne i64 %t59, 0
    %t61 = zext i1 %t62 to i32
    %t63 = icmp ne i32 %t61, 0
    br i1 %t63, label %calloc_pop14, label %calloc_slow12
calloc_pop14:
    %t65 = inttoptr i64 %t59 to ptr
    %t64 = load i64, ptr %t65
    %t66 = inttoptr i64 %t58 to ptr
    store i64 %t64, ptr %t66
    %t67 = inttoptr i64 %t59 to ptr
    store i64 1, ptr %t67
    %t68 = add i64 %t59, 8
    store i64 %t68, ptr %t48
    br label %calloc_done15
calloc_slow12:
    %t69 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t69, ptr %t48
    br label %calloc_done15
calloc_done15:
    %t70 = load i64, ptr %t48
    %t71 = inttoptr i64 %t70 to ptr
    store i64 4, ptr %t71
    %t72 = add i64 %t70, 8
    %t73 = inttoptr i64 %t72 to ptr
    store i64 0, ptr %t73
    %t74 = add i64 %t70, 16
    %t75 = inttoptr i64 %t74 to ptr
    store i64 0, ptr %t75
    %t76 = add i64 %t70, 8
    %t78 = icmp eq i64 %t4, 0
    %t77 = zext i1 %t78 to i32
    %t79 = icmp ne i32 %t77, 0
    br i1 %t79, label %retain_skip17, label %retain16
retain16:
    %t80 = sub i64 %t4, 8
    %t81 = inttoptr i64 %t80 to ptr
    %t82 = load i64, ptr %t81, align 8
    %t83 = add i64 %t82, 1
    store i64 %t83, ptr %t81, align 8
    br label %retain_done18
retain_skip17:
    br label %retain_done18
retain_done18:
    %t84 = inttoptr i64 %t76 to ptr
    store i64 %t4, ptr %t84
    %t85 = add i64 %t70, 16
    %t86 = inttoptr i64 %t85 to ptr
    store i64 %t29, ptr %t86
    ret i64 %t70
after_return19:
    br label %fn_end20
fn_end20:
    ret i64 0
}
define i64 @nox_build_Build_artifact(i64 %rt, i64 %p_self, i64 %p_kind, i64 %p_name, i64 %p_root) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t70 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_kind, ptr %t3
    store i64 %p_name, ptr %t5
    store i64 %p_root, ptr %t7
    %t10 = load i64, ptr %t1
    %t11 = load i64, ptr %t3
    %t12 = load i64, ptr %t5
    %t14 = icmp eq i64 %t12, 0
    %t13 = zext i1 %t14 to i32
    %t15 = icmp ne i32 %t13, 0
    br i1 %t15, label %retain_skip1, label %retain0
retain0:
    %t16 = sub i64 %t12, 16
    %t18 = inttoptr i64 %t16 to ptr
    %t17 = load atomic i64, ptr %t18 monotonic, align 8
    %t20 = icmp sge i64 %t17, 536870912
    %t19 = zext i1 %t20 to i32
    %t21 = icmp ne i32 %t19, 0
    br i1 %t21, label %retain_done2, label %retain_bump3
retain_bump3:
    %t22 = inttoptr i64 %t16 to ptr
    %t23 = load i64, ptr %t22, align 8
    %t24 = add i64 %t23, 1
    store i64 %t24, ptr %t22, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t25 = load i64, ptr %t7
    %t27 = icmp eq i64 %t25, 0
    %t26 = zext i1 %t27 to i32
    %t28 = icmp ne i32 %t26, 0
    br i1 %t28, label %retain_skip5, label %retain4
retain4:
    %t29 = sub i64 %t25, 16
    %t31 = inttoptr i64 %t29 to ptr
    %t30 = load atomic i64, ptr %t31 monotonic, align 8
    %t33 = icmp sge i64 %t30, 536870912
    %t32 = zext i1 %t33 to i32
    %t34 = icmp ne i32 %t32, 0
    br i1 %t34, label %retain_done6, label %retain_bump7
retain_bump7:
    %t35 = inttoptr i64 %t29 to ptr
    %t36 = load i64, ptr %t35, align 8
    %t37 = add i64 %t36, 1
    store i64 %t37, ptr %t35, align 8
    br label %retain_done6
retain_skip5:
    br label %retain_done6
retain_done6:
    %t38 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    %t39 = inttoptr i64 %t38 to ptr
    store i64 2, ptr %t39
    %t40 = add i64 %t38, 8
    %t41 = inttoptr i64 %t40 to ptr
    store i64 2, ptr %t41
    %t42 = add i64 %t38, 24
    %t43 = add i64 %t38, 16
    %t44 = inttoptr i64 %t43 to ptr
    store i64 %t42, ptr %t44
    %t45 = add i64 %t38, 24
    %t46 = inttoptr i64 %t45 to ptr
    store i64 %t12, ptr %t46
    %t47 = add i64 %t38, 32
    %t48 = inttoptr i64 %t47 to ptr
    store i64 %t25, ptr %t48
    %t49 = call i64 @nox_build_Build_node(i64 %rt, i64 %t10, i64 %t11, i64 %t38)
    %t51 = icmp eq i64 %t38, 0
    %t50 = zext i1 %t51 to i32
    %t52 = icmp ne i32 %t50, 0
    br i1 %t52, label %release_skip9, label %release8
release8:
    call void @List_str_release(i64 %rt, i64 %t38)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    %t53 = sub i64 %rt, 48
    %t55 = inttoptr i64 %t53 to ptr
    %t56 = load i8, ptr %t55, !tbaa !8
    %t54 = zext i8 %t56 to i32
    %t57 = sub i64 %rt, 64
    %t59 = inttoptr i64 %t57 to ptr
    %t58 = load i64, ptr %t59, !tbaa !8
    %t60 = icmp ne i32 %t54, 0
    br i1 %t60, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t62 = icmp ne i64 %t58, 0
    %t61 = zext i1 %t62 to i32
    br label %exc_done13
exc_slow11:
    %t63 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t64 = phi i32 [ %t61, %exc_fast12 ], [ %t63, %exc_slow11 ]
    %t65 = icmp ne i32 %t64, 0
    br i1 %t65, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret i64 0
exc_continue15:
    store i64 %t49, ptr %t9
    %t66 = load i64, ptr %t1
    %t67 = load i64, ptr %t9
    %t71 = sub i64 %rt, 24
    %t73 = inttoptr i64 %t71 to ptr
    %t72 = load i64, ptr %t73
    %t75 = icmp eq i64 %t72, 0
    %t74 = zext i1 %t75 to i32
    %t76 = icmp ne i32 %t74, 0
    br i1 %t76, label %calloc_slow16, label %calloc_chk17
calloc_chk17:
    %t77 = sub i64 %rt, 32
    %t79 = inttoptr i64 %t77 to ptr
    %t78 = load i64, ptr %t79
    %t80 = add i64 %t78, 8
    %t82 = inttoptr i64 %t80 to ptr
    %t81 = load i64, ptr %t82
    %t84 = icmp ne i64 %t81, 0
    %t83 = zext i1 %t84 to i32
    %t85 = icmp ne i32 %t83, 0
    br i1 %t85, label %calloc_pop18, label %calloc_slow16
calloc_pop18:
    %t87 = inttoptr i64 %t81 to ptr
    %t86 = load i64, ptr %t87
    %t88 = inttoptr i64 %t80 to ptr
    store i64 %t86, ptr %t88
    %t89 = inttoptr i64 %t81 to ptr
    store i64 1, ptr %t89
    %t90 = add i64 %t81, 8
    store i64 %t90, ptr %t70
    br label %calloc_done19
calloc_slow16:
    %t91 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t91, ptr %t70
    br label %calloc_done19
calloc_done19:
    %t92 = load i64, ptr %t70
    %t93 = inttoptr i64 %t92 to ptr
    store i64 2, ptr %t93
    %t94 = add i64 %t92, 8
    %t95 = inttoptr i64 %t94 to ptr
    store i64 0, ptr %t95
    %t96 = add i64 %t92, 16
    %t97 = inttoptr i64 %t96 to ptr
    store i64 0, ptr %t97
    %t98 = add i64 %t92, 8
    %t100 = icmp eq i64 %t66, 0
    %t99 = zext i1 %t100 to i32
    %t101 = icmp ne i32 %t99, 0
    br i1 %t101, label %retain_skip21, label %retain20
retain20:
    %t102 = sub i64 %t66, 8
    %t103 = inttoptr i64 %t102 to ptr
    %t104 = load i64, ptr %t103, align 8
    %t105 = add i64 %t104, 1
    store i64 %t105, ptr %t103, align 8
    br label %retain_done22
retain_skip21:
    br label %retain_done22
retain_done22:
    %t106 = inttoptr i64 %t98 to ptr
    store i64 %t66, ptr %t106
    %t107 = add i64 %t92, 16
    %t108 = inttoptr i64 %t107 to ptr
    store i64 %t67, ptr %t108
    ret i64 %t92
after_return23:
    br label %fn_end24
fn_end24:
    ret i64 0
}
define i64 @nox_build_Build_exe(i64 %rt, i64 %p_self, i64 %p_name, i64 %p_root) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    store i64 %p_root, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = add i64 ptrtoint (ptr @str47 to i64), 16
    %t8 = load i64, ptr %t3
    %t9 = load i64, ptr %t5
    %t10 = call i64 @nox_build_Build_artifact(i64 %rt, i64 %t6, i64 %t7, i64 %t8, i64 %t9)
    %t11 = sub i64 %rt, 48
    %t13 = inttoptr i64 %t11 to ptr
    %t14 = load i8, ptr %t13, !tbaa !8
    %t12 = zext i8 %t14 to i32
    %t15 = sub i64 %rt, 64
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17, !tbaa !8
    %t18 = icmp ne i32 %t12, 0
    br i1 %t18, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t20 = icmp ne i64 %t16, 0
    %t19 = zext i1 %t20 to i32
    br label %exc_done2
exc_slow0:
    %t21 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t22 = phi i32 [ %t19, %exc_fast1 ], [ %t21, %exc_slow0 ]
    %t23 = icmp ne i32 %t22, 0
    br i1 %t23, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    ret i64 0
exc_continue4:
    ret i64 %t10
after_return5:
    br label %fn_end6
fn_end6:
    ret i64 0
}
define i64 @nox_build_Build_lib(i64 %rt, i64 %p_self, i64 %p_name, i64 %p_root) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    store i64 %p_root, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = add i64 ptrtoint (ptr @str48 to i64), 16
    %t8 = load i64, ptr %t3
    %t9 = load i64, ptr %t5
    %t10 = call i64 @nox_build_Build_artifact(i64 %rt, i64 %t6, i64 %t7, i64 %t8, i64 %t9)
    %t11 = sub i64 %rt, 48
    %t13 = inttoptr i64 %t11 to ptr
    %t14 = load i8, ptr %t13, !tbaa !8
    %t12 = zext i8 %t14 to i32
    %t15 = sub i64 %rt, 64
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17, !tbaa !8
    %t18 = icmp ne i32 %t12, 0
    br i1 %t18, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t20 = icmp ne i64 %t16, 0
    %t19 = zext i1 %t20 to i32
    br label %exc_done2
exc_slow0:
    %t21 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t22 = phi i32 [ %t19, %exc_fast1 ], [ %t21, %exc_slow0 ]
    %t23 = icmp ne i32 %t22, 0
    br i1 %t23, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    ret i64 0
exc_continue4:
    ret i64 %t10
after_return5:
    br label %fn_end6
fn_end6:
    ret i64 0
}
define i64 @nox_build_Build_obj(i64 %rt, i64 %p_self, i64 %p_name, i64 %p_root) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    store i64 %p_root, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = add i64 ptrtoint (ptr @str49 to i64), 16
    %t8 = load i64, ptr %t3
    %t9 = load i64, ptr %t5
    %t10 = call i64 @nox_build_Build_artifact(i64 %rt, i64 %t6, i64 %t7, i64 %t8, i64 %t9)
    %t11 = sub i64 %rt, 48
    %t13 = inttoptr i64 %t11 to ptr
    %t14 = load i8, ptr %t13, !tbaa !8
    %t12 = zext i8 %t14 to i32
    %t15 = sub i64 %rt, 64
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17, !tbaa !8
    %t18 = icmp ne i32 %t12, 0
    br i1 %t18, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t20 = icmp ne i64 %t16, 0
    %t19 = zext i1 %t20 to i32
    br label %exc_done2
exc_slow0:
    %t21 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t22 = phi i32 [ %t19, %exc_fast1 ], [ %t21, %exc_slow0 ]
    %t23 = icmp ne i32 %t22, 0
    br i1 %t23, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    ret i64 0
exc_continue4:
    ret i64 %t10
after_return5:
    br label %fn_end6
fn_end6:
    ret i64 0
}
define i64 @nox_build_Build_c_source(i64 %rt, i64 %p_self, i64 %p_path, i64 %p_flags) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t89 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_path, ptr %t3
    store i64 %p_flags, ptr %t5
    %t12 = load i64, ptr %t1
    %t13 = add i64 ptrtoint (ptr @str50 to i64), 16
    %t14 = load i64, ptr %t3
    %t16 = icmp eq i64 %t14, 0
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %retain_skip1, label %retain0
retain0:
    %t18 = sub i64 %t14, 16
    %t20 = inttoptr i64 %t18 to ptr
    %t19 = load atomic i64, ptr %t20 monotonic, align 8
    %t22 = icmp sge i64 %t19, 536870912
    %t21 = zext i1 %t22 to i32
    %t23 = icmp ne i32 %t21, 0
    br i1 %t23, label %retain_done2, label %retain_bump3
retain_bump3:
    %t24 = inttoptr i64 %t18 to ptr
    %t25 = load i64, ptr %t24, align 8
    %t26 = add i64 %t25, 1
    store i64 %t26, ptr %t24, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t27 = call i64 @nox_rc_alloc(i64 %rt, i64 32)
    %t28 = inttoptr i64 %t27 to ptr
    store i64 1, ptr %t28
    %t29 = add i64 %t27, 8
    %t30 = inttoptr i64 %t29 to ptr
    store i64 1, ptr %t30
    %t31 = add i64 %t27, 24
    %t32 = add i64 %t27, 16
    %t33 = inttoptr i64 %t32 to ptr
    store i64 %t31, ptr %t33
    %t34 = add i64 %t27, 24
    %t35 = inttoptr i64 %t34 to ptr
    store i64 %t14, ptr %t35
    %t36 = call i64 @nox_build_Build_node(i64 %rt, i64 %t12, i64 %t13, i64 %t27)
    %t38 = icmp eq i64 %t27, 0
    %t37 = zext i1 %t38 to i32
    %t39 = icmp ne i32 %t37, 0
    br i1 %t39, label %release_skip5, label %release4
release4:
    call void @List_str_release(i64 %rt, i64 %t27)
    br label %release_done6
release_skip5:
    br label %release_done6
release_done6:
    %t40 = sub i64 %rt, 48
    %t42 = inttoptr i64 %t40 to ptr
    %t43 = load i8, ptr %t42, !tbaa !8
    %t41 = zext i8 %t43 to i32
    %t44 = sub i64 %rt, 64
    %t46 = inttoptr i64 %t44 to ptr
    %t45 = load i64, ptr %t46, !tbaa !8
    %t47 = icmp ne i32 %t41, 0
    br i1 %t47, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t49 = icmp ne i64 %t45, 0
    %t48 = zext i1 %t49 to i32
    br label %exc_done9
exc_slow7:
    %t50 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t51 = phi i32 [ %t48, %exc_fast8 ], [ %t50, %exc_slow7 ]
    %t52 = icmp ne i32 %t51, 0
    br i1 %t52, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret i64 0
exc_continue11:
    store i64 %t36, ptr %t7
    store i64 0, ptr %t11
    %t53 = load i64, ptr %t5
    %t55 = inttoptr i64 %t53 to ptr
    %t54 = load i64, ptr %t55
    br label %forlist_cond12
forlist_cond12:
    %t56 = load i64, ptr %t11
    %t58 = icmp slt i64 %t56, %t54
    %t57 = zext i1 %t58 to i32
    %t59 = icmp ne i32 %t57, 0
    br i1 %t59, label %forlist_body13, label %forlist_end14
forlist_body13:
    %t60 = shl i64 %t56, 3
    %t61 = add i64 %t53, 16
    %t63 = inttoptr i64 %t61 to ptr
    %t62 = load i64, ptr %t63, !tbaa !6
    %t64 = add i64 %t62, %t60
    %t66 = inttoptr i64 %t64 to ptr
    %t65 = load i64, ptr %t66, !tbaa !2
    store i64 %t65, ptr %t9
    %t67 = load i64, ptr %t1
    %t68 = add i64 ptrtoint (ptr @str51 to i64), 16
    %t69 = load i64, ptr %t7
    %t70 = load i64, ptr %t9
    call void @nox_build_Build_edge(i64 %rt, i64 %t67, i64 %t68, i64 %t69, i64 %t70)
    %t71 = sub i64 %rt, 48
    %t73 = inttoptr i64 %t71 to ptr
    %t74 = load i8, ptr %t73, !tbaa !8
    %t72 = zext i8 %t74 to i32
    %t75 = sub i64 %rt, 64
    %t77 = inttoptr i64 %t75 to ptr
    %t76 = load i64, ptr %t77, !tbaa !8
    %t78 = icmp ne i32 %t72, 0
    br i1 %t78, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t80 = icmp ne i64 %t76, 0
    %t79 = zext i1 %t80 to i32
    br label %exc_done18
exc_slow16:
    %t81 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t82 = phi i32 [ %t79, %exc_fast17 ], [ %t81, %exc_slow16 ]
    %t83 = icmp ne i32 %t82, 0
    br i1 %t83, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret i64 0
exc_continue20:
    br label %forlist_step15
forlist_step15:
    %t84 = load i64, ptr %t11
    %t85 = add i64 %t84, 1
    store i64 %t85, ptr %t11
    br label %forlist_cond12
forlist_end14:
    %t86 = load i64, ptr %t7
    %t90 = sub i64 %rt, 24
    %t92 = inttoptr i64 %t90 to ptr
    %t91 = load i64, ptr %t92
    %t94 = icmp eq i64 %t91, 0
    %t93 = zext i1 %t94 to i32
    %t95 = icmp ne i32 %t93, 0
    br i1 %t95, label %calloc_slow21, label %calloc_chk22
calloc_chk22:
    %t96 = sub i64 %rt, 32
    %t98 = inttoptr i64 %t96 to ptr
    %t97 = load i64, ptr %t98
    %t99 = add i64 %t97, 8
    %t101 = inttoptr i64 %t99 to ptr
    %t100 = load i64, ptr %t101
    %t103 = icmp ne i64 %t100, 0
    %t102 = zext i1 %t103 to i32
    %t104 = icmp ne i32 %t102, 0
    br i1 %t104, label %calloc_pop23, label %calloc_slow21
calloc_pop23:
    %t106 = inttoptr i64 %t100 to ptr
    %t105 = load i64, ptr %t106
    %t107 = inttoptr i64 %t99 to ptr
    store i64 %t105, ptr %t107
    %t108 = inttoptr i64 %t100 to ptr
    store i64 1, ptr %t108
    %t109 = add i64 %t100, 8
    store i64 %t109, ptr %t89
    br label %calloc_done24
calloc_slow21:
    %t110 = call i64 @nox_rc_alloc(i64 %rt, i64 16)
    store i64 %t110, ptr %t89
    br label %calloc_done24
calloc_done24:
    %t111 = load i64, ptr %t89
    %t112 = inttoptr i64 %t111 to ptr
    store i64 5, ptr %t112
    %t113 = add i64 %t111, 8
    %t114 = inttoptr i64 %t113 to ptr
    store i64 0, ptr %t114
    %t115 = add i64 %t111, 8
    %t116 = inttoptr i64 %t115 to ptr
    store i64 %t86, ptr %t116
    ret i64 %t111
after_return25:
    br label %fn_end26
fn_end26:
    ret i64 0
}
define void @nox_build_Build_install(i64 %rt, i64 %p_self, i64 %p_a) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_a, ptr %t3
    %t6 = load i64, ptr %t1
    %t7 = add i64 ptrtoint (ptr @str52 to i64), 16
    %t8 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    %t9 = inttoptr i64 %t8 to ptr
    store i64 0, ptr %t9
    %t10 = add i64 %t8, 8
    %t11 = inttoptr i64 %t10 to ptr
    store i64 0, ptr %t11
    %t12 = add i64 %t8, 24
    %t13 = add i64 %t8, 16
    %t14 = inttoptr i64 %t13 to ptr
    store i64 %t12, ptr %t14
    %t15 = call i64 @nox_build_Build_node(i64 %rt, i64 %t6, i64 %t7, i64 %t8)
    %t17 = icmp eq i64 %t8, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %release_skip1, label %release0
release0:
    call void @List_str_release(i64 %rt, i64 %t8)
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t19 = sub i64 %rt, 48
    %t21 = inttoptr i64 %t19 to ptr
    %t22 = load i8, ptr %t21, !tbaa !8
    %t20 = zext i8 %t22 to i32
    %t23 = sub i64 %rt, 64
    %t25 = inttoptr i64 %t23 to ptr
    %t24 = load i64, ptr %t25, !tbaa !8
    %t26 = icmp ne i32 %t20, 0
    br i1 %t26, label %exc_slow3, label %exc_fast4
exc_fast4:
    %t28 = icmp ne i64 %t24, 0
    %t27 = zext i1 %t28 to i32
    br label %exc_done5
exc_slow3:
    %t29 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done5
exc_done5:
    %t30 = phi i32 [ %t27, %exc_fast4 ], [ %t29, %exc_slow3 ]
    %t31 = icmp ne i32 %t30, 0
    br i1 %t31, label %exc_propagate6, label %exc_continue7
exc_propagate6:
    ret void
exc_continue7:
    store i64 %t15, ptr %t5
    %t32 = load i64, ptr %t1
    %t33 = add i64 ptrtoint (ptr @str53 to i64), 16
    %t34 = load i64, ptr %t5
    %t35 = load i64, ptr %t3
    %t36 = add i64 %t35, 16
    %t38 = inttoptr i64 %t36 to ptr
    %t37 = load i64, ptr %t38
    %t39 = call i64 @nox_int_to_str(i64 %rt, i64 %t37)
    call void @nox_build_Build_edge(i64 %rt, i64 %t32, i64 %t33, i64 %t34, i64 %t39)
    %t41 = icmp eq i64 %t39, 0
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %release_skip9, label %release8
release8:
    %t43 = sub i64 %t39, 16
    %t45 = inttoptr i64 %t43 to ptr
    %t44 = load atomic i64, ptr %t45 monotonic, align 8
    %t47 = icmp sge i64 %t44, 536870912
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %str_free_done13, label %str_rel_atomic14
str_rel_atomic14:
    %t49 = sub i64 %t39, 16
    %t50 = inttoptr i64 %t49 to ptr
    %t51 = load i64, ptr %t50, align 8
    %t52 = sub i64 %t51, 1
    store i64 %t52, ptr %t50, align 8
    %t54 = icmp sle i64 %t52, 0
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %str_free11, label %str_free_skip12
str_free11:
    call void @nox_str_free_now(i64 %rt, i64 %t39)
    br label %str_free_done13
str_free_skip12:
    br label %str_free_done13
str_free_done13:
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    %t56 = sub i64 %rt, 48
    %t58 = inttoptr i64 %t56 to ptr
    %t59 = load i8, ptr %t58, !tbaa !8
    %t57 = zext i8 %t59 to i32
    %t60 = sub i64 %rt, 64
    %t62 = inttoptr i64 %t60 to ptr
    %t61 = load i64, ptr %t62, !tbaa !8
    %t63 = icmp ne i32 %t57, 0
    br i1 %t63, label %exc_slow15, label %exc_fast16
exc_fast16:
    %t65 = icmp ne i64 %t61, 0
    %t64 = zext i1 %t65 to i32
    br label %exc_done17
exc_slow15:
    %t66 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done17
exc_done17:
    %t67 = phi i32 [ %t64, %exc_fast16 ], [ %t66, %exc_slow15 ]
    %t68 = icmp ne i32 %t67, 0
    br i1 %t68, label %exc_propagate18, label %exc_continue19
exc_propagate18:
    ret void
exc_continue19:
    %t69 = load i64, ptr %t1
    %t70 = add i64 ptrtoint (ptr @str54 to i64), 16
    %t71 = load i64, ptr %t1
    %t72 = add i64 %t71, 40
    %t74 = inttoptr i64 %t72 to ptr
    %t73 = load i64, ptr %t74
    %t75 = load i64, ptr %t5
    %t76 = call i64 @nox_int_to_str(i64 %rt, i64 %t75)
    call void @nox_build_Build_edge(i64 %rt, i64 %t69, i64 %t70, i64 %t73, i64 %t76)
    %t78 = icmp eq i64 %t76, 0
    %t77 = zext i1 %t78 to i32
    %t79 = icmp ne i32 %t77, 0
    br i1 %t79, label %release_skip21, label %release20
release20:
    %t80 = sub i64 %t76, 16
    %t82 = inttoptr i64 %t80 to ptr
    %t81 = load atomic i64, ptr %t82 monotonic, align 8
    %t84 = icmp sge i64 %t81, 536870912
    %t83 = zext i1 %t84 to i32
    %t85 = icmp ne i32 %t83, 0
    br i1 %t85, label %str_free_done25, label %str_rel_atomic26
str_rel_atomic26:
    %t86 = sub i64 %t76, 16
    %t87 = inttoptr i64 %t86 to ptr
    %t88 = load i64, ptr %t87, align 8
    %t89 = sub i64 %t88, 1
    store i64 %t89, ptr %t87, align 8
    %t91 = icmp sle i64 %t89, 0
    %t90 = zext i1 %t91 to i32
    %t92 = icmp ne i32 %t90, 0
    br i1 %t92, label %str_free23, label %str_free_skip24
str_free23:
    call void @nox_str_free_now(i64 %rt, i64 %t76)
    br label %str_free_done25
str_free_skip24:
    br label %str_free_done25
str_free_done25:
    br label %release_done22
release_skip21:
    br label %release_done22
release_done22:
    %t93 = sub i64 %rt, 48
    %t95 = inttoptr i64 %t93 to ptr
    %t96 = load i8, ptr %t95, !tbaa !8
    %t94 = zext i8 %t96 to i32
    %t97 = sub i64 %rt, 64
    %t99 = inttoptr i64 %t97 to ptr
    %t98 = load i64, ptr %t99, !tbaa !8
    %t100 = icmp ne i32 %t94, 0
    br i1 %t100, label %exc_slow27, label %exc_fast28
exc_fast28:
    %t102 = icmp ne i64 %t98, 0
    %t101 = zext i1 %t102 to i32
    br label %exc_done29
exc_slow27:
    %t103 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done29
exc_done29:
    %t104 = phi i32 [ %t101, %exc_fast28 ], [ %t103, %exc_slow27 ]
    %t105 = icmp ne i32 %t104, 0
    br i1 %t105, label %exc_propagate30, label %exc_continue31
exc_propagate30:
    ret void
exc_continue31:
    br label %fn_end32
fn_end32:
    ret void
}
define i64 @nox_build_Build_test(i64 %rt, i64 %p_self, i64 %p_root) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t88 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_root, ptr %t3
    %t6 = load i64, ptr %t1
    %t7 = add i64 ptrtoint (ptr @str55 to i64), 16
    %t8 = load i64, ptr %t3
    %t10 = icmp eq i64 %t8, 0
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %retain_skip1, label %retain0
retain0:
    %t12 = sub i64 %t8, 16
    %t14 = inttoptr i64 %t12 to ptr
    %t13 = load atomic i64, ptr %t14 monotonic, align 8
    %t16 = icmp sge i64 %t13, 536870912
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %retain_done2, label %retain_bump3
retain_bump3:
    %t18 = inttoptr i64 %t12 to ptr
    %t19 = load i64, ptr %t18, align 8
    %t20 = add i64 %t19, 1
    store i64 %t20, ptr %t18, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t21 = call i64 @nox_rc_alloc(i64 %rt, i64 32)
    %t22 = inttoptr i64 %t21 to ptr
    store i64 1, ptr %t22
    %t23 = add i64 %t21, 8
    %t24 = inttoptr i64 %t23 to ptr
    store i64 1, ptr %t24
    %t25 = add i64 %t21, 24
    %t26 = add i64 %t21, 16
    %t27 = inttoptr i64 %t26 to ptr
    store i64 %t25, ptr %t27
    %t28 = add i64 %t21, 24
    %t29 = inttoptr i64 %t28 to ptr
    store i64 %t8, ptr %t29
    %t30 = call i64 @nox_build_Build_node(i64 %rt, i64 %t6, i64 %t7, i64 %t21)
    %t32 = icmp eq i64 %t21, 0
    %t31 = zext i1 %t32 to i32
    %t33 = icmp ne i32 %t31, 0
    br i1 %t33, label %release_skip5, label %release4
release4:
    call void @List_str_release(i64 %rt, i64 %t21)
    br label %release_done6
release_skip5:
    br label %release_done6
release_done6:
    %t34 = sub i64 %rt, 48
    %t36 = inttoptr i64 %t34 to ptr
    %t37 = load i8, ptr %t36, !tbaa !8
    %t35 = zext i8 %t37 to i32
    %t38 = sub i64 %rt, 64
    %t40 = inttoptr i64 %t38 to ptr
    %t39 = load i64, ptr %t40, !tbaa !8
    %t41 = icmp ne i32 %t35, 0
    br i1 %t41, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t43 = icmp ne i64 %t39, 0
    %t42 = zext i1 %t43 to i32
    br label %exc_done9
exc_slow7:
    %t44 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t45 = phi i32 [ %t42, %exc_fast8 ], [ %t44, %exc_slow7 ]
    %t46 = icmp ne i32 %t45, 0
    br i1 %t46, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret i64 0
exc_continue11:
    store i64 %t30, ptr %t5
    %t47 = load i64, ptr %t1
    %t48 = add i64 ptrtoint (ptr @str56 to i64), 16
    %t49 = load i64, ptr %t1
    %t50 = add i64 %t49, 48
    %t52 = inttoptr i64 %t50 to ptr
    %t51 = load i64, ptr %t52
    %t53 = load i64, ptr %t5
    %t54 = call i64 @nox_int_to_str(i64 %rt, i64 %t53)
    call void @nox_build_Build_edge(i64 %rt, i64 %t47, i64 %t48, i64 %t51, i64 %t54)
    %t56 = icmp eq i64 %t54, 0
    %t55 = zext i1 %t56 to i32
    %t57 = icmp ne i32 %t55, 0
    br i1 %t57, label %release_skip13, label %release12
release12:
    %t58 = sub i64 %t54, 16
    %t60 = inttoptr i64 %t58 to ptr
    %t59 = load atomic i64, ptr %t60 monotonic, align 8
    %t62 = icmp sge i64 %t59, 536870912
    %t61 = zext i1 %t62 to i32
    %t63 = icmp ne i32 %t61, 0
    br i1 %t63, label %str_free_done17, label %str_rel_atomic18
str_rel_atomic18:
    %t64 = sub i64 %t54, 16
    %t65 = inttoptr i64 %t64 to ptr
    %t66 = load i64, ptr %t65, align 8
    %t67 = sub i64 %t66, 1
    store i64 %t67, ptr %t65, align 8
    %t69 = icmp sle i64 %t67, 0
    %t68 = zext i1 %t69 to i32
    %t70 = icmp ne i32 %t68, 0
    br i1 %t70, label %str_free15, label %str_free_skip16
str_free15:
    call void @nox_str_free_now(i64 %rt, i64 %t54)
    br label %str_free_done17
str_free_skip16:
    br label %str_free_done17
str_free_done17:
    br label %release_done14
release_skip13:
    br label %release_done14
release_done14:
    %t71 = sub i64 %rt, 48
    %t73 = inttoptr i64 %t71 to ptr
    %t74 = load i8, ptr %t73, !tbaa !8
    %t72 = zext i8 %t74 to i32
    %t75 = sub i64 %rt, 64
    %t77 = inttoptr i64 %t75 to ptr
    %t76 = load i64, ptr %t77, !tbaa !8
    %t78 = icmp ne i32 %t72, 0
    br i1 %t78, label %exc_slow19, label %exc_fast20
exc_fast20:
    %t80 = icmp ne i64 %t76, 0
    %t79 = zext i1 %t80 to i32
    br label %exc_done21
exc_slow19:
    %t81 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done21
exc_done21:
    %t82 = phi i32 [ %t79, %exc_fast20 ], [ %t81, %exc_slow19 ]
    %t83 = icmp ne i32 %t82, 0
    br i1 %t83, label %exc_propagate22, label %exc_continue23
exc_propagate22:
    ret i64 0
exc_continue23:
    %t84 = load i64, ptr %t1
    %t85 = load i64, ptr %t5
    %t89 = sub i64 %rt, 24
    %t91 = inttoptr i64 %t89 to ptr
    %t90 = load i64, ptr %t91
    %t93 = icmp eq i64 %t90, 0
    %t92 = zext i1 %t93 to i32
    %t94 = icmp ne i32 %t92, 0
    br i1 %t94, label %calloc_slow24, label %calloc_chk25
calloc_chk25:
    %t95 = sub i64 %rt, 32
    %t97 = inttoptr i64 %t95 to ptr
    %t96 = load i64, ptr %t97
    %t98 = add i64 %t96, 8
    %t100 = inttoptr i64 %t98 to ptr
    %t99 = load i64, ptr %t100
    %t102 = icmp ne i64 %t99, 0
    %t101 = zext i1 %t102 to i32
    %t103 = icmp ne i32 %t101, 0
    br i1 %t103, label %calloc_pop26, label %calloc_slow24
calloc_pop26:
    %t105 = inttoptr i64 %t99 to ptr
    %t104 = load i64, ptr %t105
    %t106 = inttoptr i64 %t98 to ptr
    store i64 %t104, ptr %t106
    %t107 = inttoptr i64 %t99 to ptr
    store i64 1, ptr %t107
    %t108 = add i64 %t99, 8
    store i64 %t108, ptr %t88
    br label %calloc_done27
calloc_slow24:
    %t109 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t109, ptr %t88
    br label %calloc_done27
calloc_done27:
    %t110 = load i64, ptr %t88
    %t111 = inttoptr i64 %t110 to ptr
    store i64 6, ptr %t111
    %t112 = add i64 %t110, 8
    %t113 = inttoptr i64 %t112 to ptr
    store i64 0, ptr %t113
    %t114 = add i64 %t110, 16
    %t115 = inttoptr i64 %t114 to ptr
    store i64 0, ptr %t115
    %t116 = add i64 %t110, 8
    %t118 = icmp eq i64 %t84, 0
    %t117 = zext i1 %t118 to i32
    %t119 = icmp ne i32 %t117, 0
    br i1 %t119, label %retain_skip29, label %retain28
retain28:
    %t120 = sub i64 %t84, 8
    %t121 = inttoptr i64 %t120 to ptr
    %t122 = load i64, ptr %t121, align 8
    %t123 = add i64 %t122, 1
    store i64 %t123, ptr %t121, align 8
    br label %retain_done30
retain_skip29:
    br label %retain_done30
retain_done30:
    %t124 = inttoptr i64 %t116 to ptr
    store i64 %t84, ptr %t124
    %t125 = add i64 %t110, 16
    %t126 = inttoptr i64 %t125 to ptr
    store i64 %t85, ptr %t126
    ret i64 %t110
after_return31:
    br label %fn_end32
fn_end32:
    ret i64 0
}
define i64 @nox_build_Build_run(i64 %rt, i64 %p_self, i64 %p_a, i64 %p_args) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t112 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_a, ptr %t3
    store i64 %p_args, ptr %t5
    %t12 = load i64, ptr %t1
    %t13 = add i64 ptrtoint (ptr @str57 to i64), 16
    %t14 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    %t15 = inttoptr i64 %t14 to ptr
    store i64 0, ptr %t15
    %t16 = add i64 %t14, 8
    %t17 = inttoptr i64 %t16 to ptr
    store i64 0, ptr %t17
    %t18 = add i64 %t14, 24
    %t19 = add i64 %t14, 16
    %t20 = inttoptr i64 %t19 to ptr
    store i64 %t18, ptr %t20
    %t21 = call i64 @nox_build_Build_node(i64 %rt, i64 %t12, i64 %t13, i64 %t14)
    %t23 = icmp eq i64 %t14, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %release_skip1, label %release0
release0:
    call void @List_str_release(i64 %rt, i64 %t14)
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t25 = sub i64 %rt, 48
    %t27 = inttoptr i64 %t25 to ptr
    %t28 = load i8, ptr %t27, !tbaa !8
    %t26 = zext i8 %t28 to i32
    %t29 = sub i64 %rt, 64
    %t31 = inttoptr i64 %t29 to ptr
    %t30 = load i64, ptr %t31, !tbaa !8
    %t32 = icmp ne i32 %t26, 0
    br i1 %t32, label %exc_slow3, label %exc_fast4
exc_fast4:
    %t34 = icmp ne i64 %t30, 0
    %t33 = zext i1 %t34 to i32
    br label %exc_done5
exc_slow3:
    %t35 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done5
exc_done5:
    %t36 = phi i32 [ %t33, %exc_fast4 ], [ %t35, %exc_slow3 ]
    %t37 = icmp ne i32 %t36, 0
    br i1 %t37, label %exc_propagate6, label %exc_continue7
exc_propagate6:
    ret i64 0
exc_continue7:
    store i64 %t21, ptr %t7
    %t38 = load i64, ptr %t1
    %t39 = add i64 ptrtoint (ptr @str58 to i64), 16
    %t40 = load i64, ptr %t7
    %t41 = load i64, ptr %t3
    %t42 = add i64 %t41, 16
    %t44 = inttoptr i64 %t42 to ptr
    %t43 = load i64, ptr %t44
    %t45 = call i64 @nox_int_to_str(i64 %rt, i64 %t43)
    call void @nox_build_Build_edge(i64 %rt, i64 %t38, i64 %t39, i64 %t40, i64 %t45)
    %t47 = icmp eq i64 %t45, 0
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %release_skip9, label %release8
release8:
    %t49 = sub i64 %t45, 16
    %t51 = inttoptr i64 %t49 to ptr
    %t50 = load atomic i64, ptr %t51 monotonic, align 8
    %t53 = icmp sge i64 %t50, 536870912
    %t52 = zext i1 %t53 to i32
    %t54 = icmp ne i32 %t52, 0
    br i1 %t54, label %str_free_done13, label %str_rel_atomic14
str_rel_atomic14:
    %t55 = sub i64 %t45, 16
    %t56 = inttoptr i64 %t55 to ptr
    %t57 = load i64, ptr %t56, align 8
    %t58 = sub i64 %t57, 1
    store i64 %t58, ptr %t56, align 8
    %t60 = icmp sle i64 %t58, 0
    %t59 = zext i1 %t60 to i32
    %t61 = icmp ne i32 %t59, 0
    br i1 %t61, label %str_free11, label %str_free_skip12
str_free11:
    call void @nox_str_free_now(i64 %rt, i64 %t45)
    br label %str_free_done13
str_free_skip12:
    br label %str_free_done13
str_free_done13:
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    %t62 = sub i64 %rt, 48
    %t64 = inttoptr i64 %t62 to ptr
    %t65 = load i8, ptr %t64, !tbaa !8
    %t63 = zext i8 %t65 to i32
    %t66 = sub i64 %rt, 64
    %t68 = inttoptr i64 %t66 to ptr
    %t67 = load i64, ptr %t68, !tbaa !8
    %t69 = icmp ne i32 %t63, 0
    br i1 %t69, label %exc_slow15, label %exc_fast16
exc_fast16:
    %t71 = icmp ne i64 %t67, 0
    %t70 = zext i1 %t71 to i32
    br label %exc_done17
exc_slow15:
    %t72 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done17
exc_done17:
    %t73 = phi i32 [ %t70, %exc_fast16 ], [ %t72, %exc_slow15 ]
    %t74 = icmp ne i32 %t73, 0
    br i1 %t74, label %exc_propagate18, label %exc_continue19
exc_propagate18:
    ret i64 0
exc_continue19:
    store i64 0, ptr %t11
    %t75 = load i64, ptr %t5
    %t77 = inttoptr i64 %t75 to ptr
    %t76 = load i64, ptr %t77
    br label %forlist_cond20
forlist_cond20:
    %t78 = load i64, ptr %t11
    %t80 = icmp slt i64 %t78, %t76
    %t79 = zext i1 %t80 to i32
    %t81 = icmp ne i32 %t79, 0
    br i1 %t81, label %forlist_body21, label %forlist_end22
forlist_body21:
    %t82 = shl i64 %t78, 3
    %t83 = add i64 %t75, 16
    %t85 = inttoptr i64 %t83 to ptr
    %t84 = load i64, ptr %t85, !tbaa !6
    %t86 = add i64 %t84, %t82
    %t88 = inttoptr i64 %t86 to ptr
    %t87 = load i64, ptr %t88, !tbaa !2
    store i64 %t87, ptr %t9
    %t89 = load i64, ptr %t1
    %t90 = add i64 ptrtoint (ptr @str59 to i64), 16
    %t91 = load i64, ptr %t7
    %t92 = load i64, ptr %t9
    call void @nox_build_Build_edge(i64 %rt, i64 %t89, i64 %t90, i64 %t91, i64 %t92)
    %t93 = sub i64 %rt, 48
    %t95 = inttoptr i64 %t93 to ptr
    %t96 = load i8, ptr %t95, !tbaa !8
    %t94 = zext i8 %t96 to i32
    %t97 = sub i64 %rt, 64
    %t99 = inttoptr i64 %t97 to ptr
    %t98 = load i64, ptr %t99, !tbaa !8
    %t100 = icmp ne i32 %t94, 0
    br i1 %t100, label %exc_slow24, label %exc_fast25
exc_fast25:
    %t102 = icmp ne i64 %t98, 0
    %t101 = zext i1 %t102 to i32
    br label %exc_done26
exc_slow24:
    %t103 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done26
exc_done26:
    %t104 = phi i32 [ %t101, %exc_fast25 ], [ %t103, %exc_slow24 ]
    %t105 = icmp ne i32 %t104, 0
    br i1 %t105, label %exc_propagate27, label %exc_continue28
exc_propagate27:
    ret i64 0
exc_continue28:
    br label %forlist_step23
forlist_step23:
    %t106 = load i64, ptr %t11
    %t107 = add i64 %t106, 1
    store i64 %t107, ptr %t11
    br label %forlist_cond20
forlist_end22:
    %t108 = load i64, ptr %t1
    %t109 = load i64, ptr %t7
    %t113 = sub i64 %rt, 24
    %t115 = inttoptr i64 %t113 to ptr
    %t114 = load i64, ptr %t115
    %t117 = icmp eq i64 %t114, 0
    %t116 = zext i1 %t117 to i32
    %t118 = icmp ne i32 %t116, 0
    br i1 %t118, label %calloc_slow29, label %calloc_chk30
calloc_chk30:
    %t119 = sub i64 %rt, 32
    %t121 = inttoptr i64 %t119 to ptr
    %t120 = load i64, ptr %t121
    %t122 = add i64 %t120, 8
    %t124 = inttoptr i64 %t122 to ptr
    %t123 = load i64, ptr %t124
    %t126 = icmp ne i64 %t123, 0
    %t125 = zext i1 %t126 to i32
    %t127 = icmp ne i32 %t125, 0
    br i1 %t127, label %calloc_pop31, label %calloc_slow29
calloc_pop31:
    %t129 = inttoptr i64 %t123 to ptr
    %t128 = load i64, ptr %t129
    %t130 = inttoptr i64 %t122 to ptr
    store i64 %t128, ptr %t130
    %t131 = inttoptr i64 %t123 to ptr
    store i64 1, ptr %t131
    %t132 = add i64 %t123, 8
    store i64 %t132, ptr %t112
    br label %calloc_done32
calloc_slow29:
    %t133 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t133, ptr %t112
    br label %calloc_done32
calloc_done32:
    %t134 = load i64, ptr %t112
    %t135 = inttoptr i64 %t134 to ptr
    store i64 6, ptr %t135
    %t136 = add i64 %t134, 8
    %t137 = inttoptr i64 %t136 to ptr
    store i64 0, ptr %t137
    %t138 = add i64 %t134, 16
    %t139 = inttoptr i64 %t138 to ptr
    store i64 0, ptr %t139
    %t140 = add i64 %t134, 8
    %t142 = icmp eq i64 %t108, 0
    %t141 = zext i1 %t142 to i32
    %t143 = icmp ne i32 %t141, 0
    br i1 %t143, label %retain_skip34, label %retain33
retain33:
    %t144 = sub i64 %t108, 8
    %t145 = inttoptr i64 %t144 to ptr
    %t146 = load i64, ptr %t145, align 8
    %t147 = add i64 %t146, 1
    store i64 %t147, ptr %t145, align 8
    br label %retain_done35
retain_skip34:
    br label %retain_done35
retain_done35:
    %t148 = inttoptr i64 %t140 to ptr
    store i64 %t108, ptr %t148
    %t149 = add i64 %t134, 16
    %t150 = inttoptr i64 %t149 to ptr
    store i64 %t109, ptr %t150
    ret i64 %t134
after_return36:
    br label %fn_end37
fn_end37:
    ret i64 0
}
define i64 @nox_build_Build_tool(i64 %rt, i64 %p_self, i64 %p_name, i64 %p_args) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t90 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    store i64 %p_args, ptr %t5
    %t12 = load i64, ptr %t1
    %t13 = add i64 ptrtoint (ptr @str60 to i64), 16
    %t14 = load i64, ptr %t3
    %t16 = icmp eq i64 %t14, 0
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %retain_skip1, label %retain0
retain0:
    %t18 = sub i64 %t14, 16
    %t20 = inttoptr i64 %t18 to ptr
    %t19 = load atomic i64, ptr %t20 monotonic, align 8
    %t22 = icmp sge i64 %t19, 536870912
    %t21 = zext i1 %t22 to i32
    %t23 = icmp ne i32 %t21, 0
    br i1 %t23, label %retain_done2, label %retain_bump3
retain_bump3:
    %t24 = inttoptr i64 %t18 to ptr
    %t25 = load i64, ptr %t24, align 8
    %t26 = add i64 %t25, 1
    store i64 %t26, ptr %t24, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t27 = call i64 @nox_rc_alloc(i64 %rt, i64 32)
    %t28 = inttoptr i64 %t27 to ptr
    store i64 1, ptr %t28
    %t29 = add i64 %t27, 8
    %t30 = inttoptr i64 %t29 to ptr
    store i64 1, ptr %t30
    %t31 = add i64 %t27, 24
    %t32 = add i64 %t27, 16
    %t33 = inttoptr i64 %t32 to ptr
    store i64 %t31, ptr %t33
    %t34 = add i64 %t27, 24
    %t35 = inttoptr i64 %t34 to ptr
    store i64 %t14, ptr %t35
    %t36 = call i64 @nox_build_Build_node(i64 %rt, i64 %t12, i64 %t13, i64 %t27)
    %t38 = icmp eq i64 %t27, 0
    %t37 = zext i1 %t38 to i32
    %t39 = icmp ne i32 %t37, 0
    br i1 %t39, label %release_skip5, label %release4
release4:
    call void @List_str_release(i64 %rt, i64 %t27)
    br label %release_done6
release_skip5:
    br label %release_done6
release_done6:
    %t40 = sub i64 %rt, 48
    %t42 = inttoptr i64 %t40 to ptr
    %t43 = load i8, ptr %t42, !tbaa !8
    %t41 = zext i8 %t43 to i32
    %t44 = sub i64 %rt, 64
    %t46 = inttoptr i64 %t44 to ptr
    %t45 = load i64, ptr %t46, !tbaa !8
    %t47 = icmp ne i32 %t41, 0
    br i1 %t47, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t49 = icmp ne i64 %t45, 0
    %t48 = zext i1 %t49 to i32
    br label %exc_done9
exc_slow7:
    %t50 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t51 = phi i32 [ %t48, %exc_fast8 ], [ %t50, %exc_slow7 ]
    %t52 = icmp ne i32 %t51, 0
    br i1 %t52, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret i64 0
exc_continue11:
    store i64 %t36, ptr %t7
    store i64 0, ptr %t11
    %t53 = load i64, ptr %t5
    %t55 = inttoptr i64 %t53 to ptr
    %t54 = load i64, ptr %t55
    br label %forlist_cond12
forlist_cond12:
    %t56 = load i64, ptr %t11
    %t58 = icmp slt i64 %t56, %t54
    %t57 = zext i1 %t58 to i32
    %t59 = icmp ne i32 %t57, 0
    br i1 %t59, label %forlist_body13, label %forlist_end14
forlist_body13:
    %t60 = shl i64 %t56, 3
    %t61 = add i64 %t53, 16
    %t63 = inttoptr i64 %t61 to ptr
    %t62 = load i64, ptr %t63, !tbaa !6
    %t64 = add i64 %t62, %t60
    %t66 = inttoptr i64 %t64 to ptr
    %t65 = load i64, ptr %t66, !tbaa !2
    store i64 %t65, ptr %t9
    %t67 = load i64, ptr %t1
    %t68 = add i64 ptrtoint (ptr @str61 to i64), 16
    %t69 = load i64, ptr %t7
    %t70 = load i64, ptr %t9
    call void @nox_build_Build_edge(i64 %rt, i64 %t67, i64 %t68, i64 %t69, i64 %t70)
    %t71 = sub i64 %rt, 48
    %t73 = inttoptr i64 %t71 to ptr
    %t74 = load i8, ptr %t73, !tbaa !8
    %t72 = zext i8 %t74 to i32
    %t75 = sub i64 %rt, 64
    %t77 = inttoptr i64 %t75 to ptr
    %t76 = load i64, ptr %t77, !tbaa !8
    %t78 = icmp ne i32 %t72, 0
    br i1 %t78, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t80 = icmp ne i64 %t76, 0
    %t79 = zext i1 %t80 to i32
    br label %exc_done18
exc_slow16:
    %t81 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t82 = phi i32 [ %t79, %exc_fast17 ], [ %t81, %exc_slow16 ]
    %t83 = icmp ne i32 %t82, 0
    br i1 %t83, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret i64 0
exc_continue20:
    br label %forlist_step15
forlist_step15:
    %t84 = load i64, ptr %t11
    %t85 = add i64 %t84, 1
    store i64 %t85, ptr %t11
    br label %forlist_cond12
forlist_end14:
    %t86 = load i64, ptr %t1
    %t87 = load i64, ptr %t7
    %t91 = sub i64 %rt, 24
    %t93 = inttoptr i64 %t91 to ptr
    %t92 = load i64, ptr %t93
    %t95 = icmp eq i64 %t92, 0
    %t94 = zext i1 %t95 to i32
    %t96 = icmp ne i32 %t94, 0
    br i1 %t96, label %calloc_slow21, label %calloc_chk22
calloc_chk22:
    %t97 = sub i64 %rt, 32
    %t99 = inttoptr i64 %t97 to ptr
    %t98 = load i64, ptr %t99
    %t100 = add i64 %t98, 8
    %t102 = inttoptr i64 %t100 to ptr
    %t101 = load i64, ptr %t102
    %t104 = icmp ne i64 %t101, 0
    %t103 = zext i1 %t104 to i32
    %t105 = icmp ne i32 %t103, 0
    br i1 %t105, label %calloc_pop23, label %calloc_slow21
calloc_pop23:
    %t107 = inttoptr i64 %t101 to ptr
    %t106 = load i64, ptr %t107
    %t108 = inttoptr i64 %t100 to ptr
    store i64 %t106, ptr %t108
    %t109 = inttoptr i64 %t101 to ptr
    store i64 1, ptr %t109
    %t110 = add i64 %t101, 8
    store i64 %t110, ptr %t90
    br label %calloc_done24
calloc_slow21:
    %t111 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t111, ptr %t90
    br label %calloc_done24
calloc_done24:
    %t112 = load i64, ptr %t90
    %t113 = inttoptr i64 %t112 to ptr
    store i64 6, ptr %t113
    %t114 = add i64 %t112, 8
    %t115 = inttoptr i64 %t114 to ptr
    store i64 0, ptr %t115
    %t116 = add i64 %t112, 16
    %t117 = inttoptr i64 %t116 to ptr
    store i64 0, ptr %t117
    %t118 = add i64 %t112, 8
    %t120 = icmp eq i64 %t86, 0
    %t119 = zext i1 %t120 to i32
    %t121 = icmp ne i32 %t119, 0
    br i1 %t121, label %retain_skip26, label %retain25
retain25:
    %t122 = sub i64 %t86, 8
    %t123 = inttoptr i64 %t122 to ptr
    %t124 = load i64, ptr %t123, align 8
    %t125 = add i64 %t124, 1
    store i64 %t125, ptr %t123, align 8
    br label %retain_done27
retain_skip26:
    br label %retain_done27
retain_done27:
    %t126 = inttoptr i64 %t118 to ptr
    store i64 %t86, ptr %t126
    %t127 = add i64 %t112, 16
    %t128 = inttoptr i64 %t127 to ptr
    store i64 %t87, ptr %t128
    ret i64 %t112
after_return28:
    br label %fn_end29
fn_end29:
    ret i64 0
}
define i64 @nox_build_Build_codegen(i64 %rt, i64 %p_self, i64 %p_root, i64 %p_output) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t71 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_root, ptr %t3
    store i64 %p_output, ptr %t5
    %t8 = load i64, ptr %t1
    %t9 = add i64 ptrtoint (ptr @str62 to i64), 16
    %t10 = load i64, ptr %t3
    %t12 = icmp eq i64 %t10, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %retain_skip1, label %retain0
retain0:
    %t14 = sub i64 %t10, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load atomic i64, ptr %t16 monotonic, align 8
    %t18 = icmp sge i64 %t15, 536870912
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %retain_done2, label %retain_bump3
retain_bump3:
    %t20 = inttoptr i64 %t14 to ptr
    %t21 = load i64, ptr %t20, align 8
    %t22 = add i64 %t21, 1
    store i64 %t22, ptr %t20, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t23 = load i64, ptr %t5
    %t25 = icmp eq i64 %t23, 0
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %retain_skip5, label %retain4
retain4:
    %t27 = sub i64 %t23, 16
    %t29 = inttoptr i64 %t27 to ptr
    %t28 = load atomic i64, ptr %t29 monotonic, align 8
    %t31 = icmp sge i64 %t28, 536870912
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %retain_done6, label %retain_bump7
retain_bump7:
    %t33 = inttoptr i64 %t27 to ptr
    %t34 = load i64, ptr %t33, align 8
    %t35 = add i64 %t34, 1
    store i64 %t35, ptr %t33, align 8
    br label %retain_done6
retain_skip5:
    br label %retain_done6
retain_done6:
    %t36 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    %t37 = inttoptr i64 %t36 to ptr
    store i64 2, ptr %t37
    %t38 = add i64 %t36, 8
    %t39 = inttoptr i64 %t38 to ptr
    store i64 2, ptr %t39
    %t40 = add i64 %t36, 24
    %t41 = add i64 %t36, 16
    %t42 = inttoptr i64 %t41 to ptr
    store i64 %t40, ptr %t42
    %t43 = add i64 %t36, 24
    %t44 = inttoptr i64 %t43 to ptr
    store i64 %t10, ptr %t44
    %t45 = add i64 %t36, 32
    %t46 = inttoptr i64 %t45 to ptr
    store i64 %t23, ptr %t46
    %t47 = call i64 @nox_build_Build_node(i64 %rt, i64 %t8, i64 %t9, i64 %t36)
    %t49 = icmp eq i64 %t36, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %release_skip9, label %release8
release8:
    call void @List_str_release(i64 %rt, i64 %t36)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    %t51 = sub i64 %rt, 48
    %t53 = inttoptr i64 %t51 to ptr
    %t54 = load i8, ptr %t53, !tbaa !8
    %t52 = zext i8 %t54 to i32
    %t55 = sub i64 %rt, 64
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57, !tbaa !8
    %t58 = icmp ne i32 %t52, 0
    br i1 %t58, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t60 = icmp ne i64 %t56, 0
    %t59 = zext i1 %t60 to i32
    br label %exc_done13
exc_slow11:
    %t61 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t62 = phi i32 [ %t59, %exc_fast12 ], [ %t61, %exc_slow11 ]
    %t63 = icmp ne i32 %t62, 0
    br i1 %t63, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret i64 0
exc_continue15:
    store i64 %t47, ptr %t7
    %t64 = load i64, ptr %t1
    %t65 = load i64, ptr %t7
    %t66 = add i64 ptrtoint (ptr @str63 to i64), 16
    %t67 = load i64, ptr %t5
    %t68 = call i64 @nox_str_concat(i64 %rt, i64 %t66, i64 %t67)
    %t72 = sub i64 %rt, 24
    %t74 = inttoptr i64 %t72 to ptr
    %t73 = load i64, ptr %t74
    %t76 = icmp eq i64 %t73, 0
    %t75 = zext i1 %t76 to i32
    %t77 = icmp ne i32 %t75, 0
    br i1 %t77, label %calloc_slow16, label %calloc_chk17
calloc_chk17:
    %t78 = sub i64 %rt, 32
    %t80 = inttoptr i64 %t78 to ptr
    %t79 = load i64, ptr %t80
    %t81 = add i64 %t79, 16
    %t83 = inttoptr i64 %t81 to ptr
    %t82 = load i64, ptr %t83
    %t85 = icmp ne i64 %t82, 0
    %t84 = zext i1 %t85 to i32
    %t86 = icmp ne i32 %t84, 0
    br i1 %t86, label %calloc_pop18, label %calloc_slow16
calloc_pop18:
    %t88 = inttoptr i64 %t82 to ptr
    %t87 = load i64, ptr %t88
    %t89 = inttoptr i64 %t81 to ptr
    store i64 %t87, ptr %t89
    %t90 = inttoptr i64 %t82 to ptr
    store i64 1, ptr %t90
    %t91 = add i64 %t82, 8
    store i64 %t91, ptr %t71
    br label %calloc_done19
calloc_slow16:
    %t92 = call i64 @nox_rc_alloc(i64 %rt, i64 32)
    store i64 %t92, ptr %t71
    br label %calloc_done19
calloc_done19:
    %t93 = load i64, ptr %t71
    %t94 = inttoptr i64 %t93 to ptr
    store i64 3, ptr %t94
    %t95 = add i64 %t93, 8
    %t96 = inttoptr i64 %t95 to ptr
    store i64 0, ptr %t96
    %t97 = add i64 %t93, 16
    %t98 = inttoptr i64 %t97 to ptr
    store i64 0, ptr %t98
    %t99 = add i64 %t93, 24
    %t100 = inttoptr i64 %t99 to ptr
    store i64 0, ptr %t100
    %t101 = add i64 %t93, 8
    %t103 = icmp eq i64 %t64, 0
    %t102 = zext i1 %t103 to i32
    %t104 = icmp ne i32 %t102, 0
    br i1 %t104, label %retain_skip21, label %retain20
retain20:
    %t105 = sub i64 %t64, 8
    %t106 = inttoptr i64 %t105 to ptr
    %t107 = load i64, ptr %t106, align 8
    %t108 = add i64 %t107, 1
    store i64 %t108, ptr %t106, align 8
    br label %retain_done22
retain_skip21:
    br label %retain_done22
retain_done22:
    %t109 = inttoptr i64 %t101 to ptr
    store i64 %t64, ptr %t109
    %t110 = add i64 %t93, 16
    %t111 = inttoptr i64 %t110 to ptr
    store i64 %t65, ptr %t111
    %t112 = add i64 %t93, 24
    %t113 = inttoptr i64 %t112 to ptr
    store i64 %t68, ptr %t113
    ret i64 %t93
after_return23:
    br label %fn_end24
fn_end24:
    ret i64 0
}
define i64 @nox_build_Build_step(i64 %rt, i64 %p_self, i64 %p_name, i64 %p_desc) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t65 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_name, ptr %t3
    store i64 %p_desc, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = load i64, ptr %t1
    %t8 = add i64 ptrtoint (ptr @str64 to i64), 16
    %t9 = load i64, ptr %t3
    %t11 = icmp eq i64 %t9, 0
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %retain_skip1, label %retain0
retain0:
    %t13 = sub i64 %t9, 16
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load atomic i64, ptr %t15 monotonic, align 8
    %t17 = icmp sge i64 %t14, 536870912
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %retain_done2, label %retain_bump3
retain_bump3:
    %t19 = inttoptr i64 %t13 to ptr
    %t20 = load i64, ptr %t19, align 8
    %t21 = add i64 %t20, 1
    store i64 %t21, ptr %t19, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t22 = load i64, ptr %t5
    %t24 = icmp eq i64 %t22, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %retain_skip5, label %retain4
retain4:
    %t26 = sub i64 %t22, 16
    %t28 = inttoptr i64 %t26 to ptr
    %t27 = load atomic i64, ptr %t28 monotonic, align 8
    %t30 = icmp sge i64 %t27, 536870912
    %t29 = zext i1 %t30 to i32
    %t31 = icmp ne i32 %t29, 0
    br i1 %t31, label %retain_done6, label %retain_bump7
retain_bump7:
    %t32 = inttoptr i64 %t26 to ptr
    %t33 = load i64, ptr %t32, align 8
    %t34 = add i64 %t33, 1
    store i64 %t34, ptr %t32, align 8
    br label %retain_done6
retain_skip5:
    br label %retain_done6
retain_done6:
    %t35 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    %t36 = inttoptr i64 %t35 to ptr
    store i64 2, ptr %t36
    %t37 = add i64 %t35, 8
    %t38 = inttoptr i64 %t37 to ptr
    store i64 2, ptr %t38
    %t39 = add i64 %t35, 24
    %t40 = add i64 %t35, 16
    %t41 = inttoptr i64 %t40 to ptr
    store i64 %t39, ptr %t41
    %t42 = add i64 %t35, 24
    %t43 = inttoptr i64 %t42 to ptr
    store i64 %t9, ptr %t43
    %t44 = add i64 %t35, 32
    %t45 = inttoptr i64 %t44 to ptr
    store i64 %t22, ptr %t45
    %t46 = call i64 @nox_build_Build_node(i64 %rt, i64 %t7, i64 %t8, i64 %t35)
    %t48 = icmp eq i64 %t35, 0
    %t47 = zext i1 %t48 to i32
    %t49 = icmp ne i32 %t47, 0
    br i1 %t49, label %release_skip9, label %release8
release8:
    call void @List_str_release(i64 %rt, i64 %t35)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    %t50 = sub i64 %rt, 48
    %t52 = inttoptr i64 %t50 to ptr
    %t53 = load i8, ptr %t52, !tbaa !8
    %t51 = zext i8 %t53 to i32
    %t54 = sub i64 %rt, 64
    %t56 = inttoptr i64 %t54 to ptr
    %t55 = load i64, ptr %t56, !tbaa !8
    %t57 = icmp ne i32 %t51, 0
    br i1 %t57, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t59 = icmp ne i64 %t55, 0
    %t58 = zext i1 %t59 to i32
    br label %exc_done13
exc_slow11:
    %t60 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t61 = phi i32 [ %t58, %exc_fast12 ], [ %t60, %exc_slow11 ]
    %t62 = icmp ne i32 %t61, 0
    br i1 %t62, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret i64 0
exc_continue15:
    %t66 = sub i64 %rt, 24
    %t68 = inttoptr i64 %t66 to ptr
    %t67 = load i64, ptr %t68
    %t70 = icmp eq i64 %t67, 0
    %t69 = zext i1 %t70 to i32
    %t71 = icmp ne i32 %t69, 0
    br i1 %t71, label %calloc_slow16, label %calloc_chk17
calloc_chk17:
    %t72 = sub i64 %rt, 32
    %t74 = inttoptr i64 %t72 to ptr
    %t73 = load i64, ptr %t74
    %t75 = add i64 %t73, 8
    %t77 = inttoptr i64 %t75 to ptr
    %t76 = load i64, ptr %t77
    %t79 = icmp ne i64 %t76, 0
    %t78 = zext i1 %t79 to i32
    %t80 = icmp ne i32 %t78, 0
    br i1 %t80, label %calloc_pop18, label %calloc_slow16
calloc_pop18:
    %t82 = inttoptr i64 %t76 to ptr
    %t81 = load i64, ptr %t82
    %t83 = inttoptr i64 %t75 to ptr
    store i64 %t81, ptr %t83
    %t84 = inttoptr i64 %t76 to ptr
    store i64 1, ptr %t84
    %t85 = add i64 %t76, 8
    store i64 %t85, ptr %t65
    br label %calloc_done19
calloc_slow16:
    %t86 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t86, ptr %t65
    br label %calloc_done19
calloc_done19:
    %t87 = load i64, ptr %t65
    %t88 = inttoptr i64 %t87 to ptr
    store i64 6, ptr %t88
    %t89 = add i64 %t87, 8
    %t90 = inttoptr i64 %t89 to ptr
    store i64 0, ptr %t90
    %t91 = add i64 %t87, 16
    %t92 = inttoptr i64 %t91 to ptr
    store i64 0, ptr %t92
    %t93 = add i64 %t87, 8
    %t95 = icmp eq i64 %t6, 0
    %t94 = zext i1 %t95 to i32
    %t96 = icmp ne i32 %t94, 0
    br i1 %t96, label %retain_skip21, label %retain20
retain20:
    %t97 = sub i64 %t6, 8
    %t98 = inttoptr i64 %t97 to ptr
    %t99 = load i64, ptr %t98, align 8
    %t100 = add i64 %t99, 1
    store i64 %t100, ptr %t98, align 8
    br label %retain_done22
retain_skip21:
    br label %retain_done22
retain_done22:
    %t101 = inttoptr i64 %t93 to ptr
    store i64 %t6, ptr %t101
    %t102 = add i64 %t87, 16
    %t103 = inttoptr i64 %t102 to ptr
    store i64 %t46, ptr %t103
    ret i64 %t87
after_return23:
    br label %fn_end24
fn_end24:
    ret i64 0
}
define i64 @nox_build_Build_install_step(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = load i64, ptr %t1
    %t4 = add i64 %t3, 40
    %t6 = inttoptr i64 %t4 to ptr
    %t5 = load i64, ptr %t6
    %t10 = sub i64 %rt, 24
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t14 = icmp eq i64 %t11, 0
    %t13 = zext i1 %t14 to i32
    %t15 = icmp ne i32 %t13, 0
    br i1 %t15, label %calloc_slow0, label %calloc_chk1
calloc_chk1:
    %t16 = sub i64 %rt, 32
    %t18 = inttoptr i64 %t16 to ptr
    %t17 = load i64, ptr %t18
    %t19 = add i64 %t17, 8
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp ne i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %calloc_pop2, label %calloc_slow0
calloc_pop2:
    %t26 = inttoptr i64 %t20 to ptr
    %t25 = load i64, ptr %t26
    %t27 = inttoptr i64 %t19 to ptr
    store i64 %t25, ptr %t27
    %t28 = inttoptr i64 %t20 to ptr
    store i64 1, ptr %t28
    %t29 = add i64 %t20, 8
    store i64 %t29, ptr %t9
    br label %calloc_done3
calloc_slow0:
    %t30 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t30, ptr %t9
    br label %calloc_done3
calloc_done3:
    %t31 = load i64, ptr %t9
    %t32 = inttoptr i64 %t31 to ptr
    store i64 6, ptr %t32
    %t33 = add i64 %t31, 8
    %t34 = inttoptr i64 %t33 to ptr
    store i64 0, ptr %t34
    %t35 = add i64 %t31, 16
    %t36 = inttoptr i64 %t35 to ptr
    store i64 0, ptr %t36
    %t37 = add i64 %t31, 8
    %t39 = icmp eq i64 %t2, 0
    %t38 = zext i1 %t39 to i32
    %t40 = icmp ne i32 %t38, 0
    br i1 %t40, label %retain_skip5, label %retain4
retain4:
    %t41 = sub i64 %t2, 8
    %t42 = inttoptr i64 %t41 to ptr
    %t43 = load i64, ptr %t42, align 8
    %t44 = add i64 %t43, 1
    store i64 %t44, ptr %t42, align 8
    br label %retain_done6
retain_skip5:
    br label %retain_done6
retain_done6:
    %t45 = inttoptr i64 %t37 to ptr
    store i64 %t2, ptr %t45
    %t46 = add i64 %t31, 16
    %t47 = inttoptr i64 %t46 to ptr
    store i64 %t5, ptr %t47
    ret i64 %t31
after_return7:
    br label %fn_end8
fn_end8:
    ret i64 0
}
define i64 @nox_build_Build_test_step(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = load i64, ptr %t1
    %t4 = add i64 %t3, 48
    %t6 = inttoptr i64 %t4 to ptr
    %t5 = load i64, ptr %t6
    %t10 = sub i64 %rt, 24
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t14 = icmp eq i64 %t11, 0
    %t13 = zext i1 %t14 to i32
    %t15 = icmp ne i32 %t13, 0
    br i1 %t15, label %calloc_slow0, label %calloc_chk1
calloc_chk1:
    %t16 = sub i64 %rt, 32
    %t18 = inttoptr i64 %t16 to ptr
    %t17 = load i64, ptr %t18
    %t19 = add i64 %t17, 8
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp ne i64 %t20, 0
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %calloc_pop2, label %calloc_slow0
calloc_pop2:
    %t26 = inttoptr i64 %t20 to ptr
    %t25 = load i64, ptr %t26
    %t27 = inttoptr i64 %t19 to ptr
    store i64 %t25, ptr %t27
    %t28 = inttoptr i64 %t20 to ptr
    store i64 1, ptr %t28
    %t29 = add i64 %t20, 8
    store i64 %t29, ptr %t9
    br label %calloc_done3
calloc_slow0:
    %t30 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t30, ptr %t9
    br label %calloc_done3
calloc_done3:
    %t31 = load i64, ptr %t9
    %t32 = inttoptr i64 %t31 to ptr
    store i64 6, ptr %t32
    %t33 = add i64 %t31, 8
    %t34 = inttoptr i64 %t33 to ptr
    store i64 0, ptr %t34
    %t35 = add i64 %t31, 16
    %t36 = inttoptr i64 %t35 to ptr
    store i64 0, ptr %t36
    %t37 = add i64 %t31, 8
    %t39 = icmp eq i64 %t2, 0
    %t38 = zext i1 %t39 to i32
    %t40 = icmp ne i32 %t38, 0
    br i1 %t40, label %retain_skip5, label %retain4
retain4:
    %t41 = sub i64 %t2, 8
    %t42 = inttoptr i64 %t41 to ptr
    %t43 = load i64, ptr %t42, align 8
    %t44 = add i64 %t43, 1
    store i64 %t44, ptr %t42, align 8
    br label %retain_done6
retain_skip5:
    br label %retain_done6
retain_done6:
    %t45 = inttoptr i64 %t37 to ptr
    store i64 %t2, ptr %t45
    %t46 = add i64 %t31, 16
    %t47 = inttoptr i64 %t46 to ptr
    store i64 %t5, ptr %t47
    ret i64 %t31
after_return7:
    br label %fn_end8
fn_end8:
    ret i64 0
}
define void @nox_build_Build_provide(i64 %rt, i64 %p_self, i64 %p_c) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_c, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = add i64 %t4, 8
    %t7 = inttoptr i64 %t5 to ptr
    %t6 = load i64, ptr %t7
    %t8 = load i64, ptr %t1
    %t9 = add i64 %t8, 8
    %t10 = add i64 ptrtoint (ptr @str65 to i64), 16
    %t11 = load i64, ptr %t3
    %t12 = add i64 %t11, 8
    %t14 = inttoptr i64 %t12 to ptr
    %t13 = load i64, ptr %t14
    %t15 = call i64 @nox_int_to_str(i64 %rt, i64 %t13)
    %t16 = call i64 @nox_str_concat(i64 %rt, i64 %t10, i64 %t15)
    %t18 = icmp eq i64 %t15, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %release_skip1, label %release0
release0:
    %t20 = sub i64 %t15, 16
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load atomic i64, ptr %t22 monotonic, align 8
    %t24 = icmp sge i64 %t21, 536870912
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t26 = sub i64 %t15, 16
    %t27 = inttoptr i64 %t26 to ptr
    %t28 = load i64, ptr %t27, align 8
    %t29 = sub i64 %t28, 1
    store i64 %t29, ptr %t27, align 8
    %t31 = icmp sle i64 %t29, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t15)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t34 = inttoptr i64 %t9 to ptr
    %t33 = load i64, ptr %t34
    %t36 = inttoptr i64 %t33 to ptr
    %t35 = load i64, ptr %t36, !tbaa !1
    %t37 = add i64 %t33, 8
    %t39 = inttoptr i64 %t37 to ptr
    %t38 = load i64, ptr %t39, !tbaa !1
    %t41 = icmp sge i64 %t35, %t38
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %append_grow7, label %append_write8, !prof !0
append_write8:
    %t47 = mul i64 %t35, 8
    %t48 = add i64 %t33, 16
    %t50 = inttoptr i64 %t48 to ptr
    %t49 = load i64, ptr %t50, !tbaa !6
    %t51 = add i64 %t49, %t47
    %t52 = inttoptr i64 %t51 to ptr
    store i64 %t16, ptr %t52, !tbaa !2
    %t53 = add i64 %t35, 1
    %t54 = inttoptr i64 %t33 to ptr
    store i64 %t53, ptr %t54, !tbaa !1
    br label %fn_end10
fn_end10:
    ret void
append_grow7:
    %t43 = call i64 @nox_list_grow(i64 %rt, i64 %t33, i64 8)
    %t45 = icmp eq i64 %t43, 0
    %t44 = zext i1 %t45 to i32
    %t46 = icmp ne i32 %t44, 0
    br i1 %t46, label %append_oom9, label %append_write8
append_oom9:
    call void @nox_out_of_memory()
    ret void
}
define void @nox_build_Build_provide_system(i64 %rt, i64 %p_self, i64 %p_lib) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_lib, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = add i64 %t4, 8
    %t7 = inttoptr i64 %t5 to ptr
    %t6 = load i64, ptr %t7
    %t8 = load i64, ptr %t1
    %t9 = add i64 %t8, 8
    %t10 = add i64 ptrtoint (ptr @str66 to i64), 16
    %t11 = load i64, ptr %t3
    %t12 = call i64 @nox_build__esc(i64 %rt, i64 %t11)
    %t13 = sub i64 %rt, 48
    %t15 = inttoptr i64 %t13 to ptr
    %t16 = load i8, ptr %t15, !tbaa !8
    %t14 = zext i8 %t16 to i32
    %t17 = sub i64 %rt, 64
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19, !tbaa !8
    %t20 = icmp ne i32 %t14, 0
    br i1 %t20, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t22 = icmp ne i64 %t18, 0
    %t21 = zext i1 %t22 to i32
    br label %exc_done2
exc_slow0:
    %t23 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t24 = phi i32 [ %t21, %exc_fast1 ], [ %t23, %exc_slow0 ]
    %t25 = icmp ne i32 %t24, 0
    br i1 %t25, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    ret void
exc_continue4:
    %t26 = call i64 @nox_str_concat(i64 %rt, i64 %t10, i64 %t12)
    %t28 = icmp eq i64 %t12, 0
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %release_skip6, label %release5
release5:
    %t30 = sub i64 %t12, 16
    %t32 = inttoptr i64 %t30 to ptr
    %t31 = load atomic i64, ptr %t32 monotonic, align 8
    %t34 = icmp sge i64 %t31, 536870912
    %t33 = zext i1 %t34 to i32
    %t35 = icmp ne i32 %t33, 0
    br i1 %t35, label %str_free_done10, label %str_rel_atomic11
str_rel_atomic11:
    %t36 = sub i64 %t12, 16
    %t37 = inttoptr i64 %t36 to ptr
    %t38 = load i64, ptr %t37, align 8
    %t39 = sub i64 %t38, 1
    store i64 %t39, ptr %t37, align 8
    %t41 = icmp sle i64 %t39, 0
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %str_free8, label %str_free_skip9
str_free8:
    call void @nox_str_free_now(i64 %rt, i64 %t12)
    br label %str_free_done10
str_free_skip9:
    br label %str_free_done10
str_free_done10:
    br label %release_done7
release_skip6:
    br label %release_done7
release_done7:
    %t44 = inttoptr i64 %t9 to ptr
    %t43 = load i64, ptr %t44
    %t46 = inttoptr i64 %t43 to ptr
    %t45 = load i64, ptr %t46, !tbaa !1
    %t47 = add i64 %t43, 8
    %t49 = inttoptr i64 %t47 to ptr
    %t48 = load i64, ptr %t49, !tbaa !1
    %t51 = icmp sge i64 %t45, %t48
    %t50 = zext i1 %t51 to i32
    %t52 = icmp ne i32 %t50, 0
    br i1 %t52, label %append_grow12, label %append_write13, !prof !0
append_write13:
    %t57 = mul i64 %t45, 8
    %t58 = add i64 %t43, 16
    %t60 = inttoptr i64 %t58 to ptr
    %t59 = load i64, ptr %t60, !tbaa !6
    %t61 = add i64 %t59, %t57
    %t62 = inttoptr i64 %t61 to ptr
    store i64 %t26, ptr %t62, !tbaa !2
    %t63 = add i64 %t45, 1
    %t64 = inttoptr i64 %t43 to ptr
    store i64 %t63, ptr %t64, !tbaa !1
    br label %fn_end15
fn_end15:
    ret void
append_grow12:
    %t53 = call i64 @nox_list_grow(i64 %rt, i64 %t43, i64 8)
    %t55 = icmp eq i64 %t53, 0
    %t54 = zext i1 %t55 to i32
    %t56 = icmp ne i32 %t54, 0
    br i1 %t56, label %append_oom14, label %append_write13
append_oom14:
    call void @nox_out_of_memory()
    ret void
}
define void @nox_build_Build_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = add i64 %p, 8
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    call void @List_str_release(i64 %rt, i64 %t9)
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t14 = add i64 %p, 24
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t18 = icmp eq i64 %t15, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %release_skip6, label %release5
release5:
    call void @nox_dict_release(i64 %rt, i64 %t15, i32 1, i32 1, i32 0)
    br label %release_done7
release_skip6:
    br label %release_done7
release_done7:
    %t20 = add i64 %p, 32
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t24 = icmp eq i64 %t21, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %release_skip9, label %release8
release8:
    call void @List_str_release(i64 %rt, i64 %t21)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    %t26 = add i64 %p, 56
    %t28 = inttoptr i64 %t26 to ptr
    %t27 = load i64, ptr %t28
    %t30 = icmp eq i64 %t27, 0
    %t29 = zext i1 %t30 to i32
    %t31 = icmp ne i32 %t29, 0
    br i1 %t31, label %release_skip12, label %release11
release11:
    %t32 = sub i64 %t27, 16
    %t34 = inttoptr i64 %t32 to ptr
    %t33 = load atomic i64, ptr %t34 monotonic, align 8
    %t36 = icmp sge i64 %t33, 536870912
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free_done16, label %str_rel_atomic17
str_rel_atomic17:
    %t38 = sub i64 %t27, 16
    %t39 = inttoptr i64 %t38 to ptr
    %t40 = load i64, ptr %t39, align 8
    %t41 = sub i64 %t40, 1
    store i64 %t41, ptr %t39, align 8
    %t43 = icmp sle i64 %t41, 0
    %t42 = zext i1 %t43 to i32
    %t44 = icmp ne i32 %t42, 0
    br i1 %t44, label %str_free14, label %str_free_skip15
str_free14:
    call void @nox_str_free_now(i64 %rt, i64 %t27)
    br label %str_free_done16
str_free_skip15:
    br label %str_free_done16
str_free_done16:
    br label %release_done13
release_skip12:
    br label %release_done13
release_done13:
    %t45 = add i64 %p, 64
    %t47 = inttoptr i64 %t45 to ptr
    %t46 = load i64, ptr %t47
    %t49 = icmp eq i64 %t46, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %release_skip19, label %release18
release18:
    %t51 = sub i64 %t46, 16
    %t53 = inttoptr i64 %t51 to ptr
    %t52 = load atomic i64, ptr %t53 monotonic, align 8
    %t55 = icmp sge i64 %t52, 536870912
    %t54 = zext i1 %t55 to i32
    %t56 = icmp ne i32 %t54, 0
    br i1 %t56, label %str_free_done23, label %str_rel_atomic24
str_rel_atomic24:
    %t57 = sub i64 %t46, 16
    %t58 = inttoptr i64 %t57 to ptr
    %t59 = load i64, ptr %t58, align 8
    %t60 = sub i64 %t59, 1
    store i64 %t60, ptr %t58, align 8
    %t62 = icmp sle i64 %t60, 0
    %t61 = zext i1 %t62 to i32
    %t63 = icmp ne i32 %t61, 0
    br i1 %t63, label %str_free21, label %str_free_skip22
str_free21:
    call void @nox_str_free_now(i64 %rt, i64 %t46)
    br label %str_free_done23
str_free_skip22:
    br label %str_free_done23
str_free_done23:
    br label %release_done20
release_skip19:
    br label %release_done20
release_done20:
    %t64 = add i64 %p, 72
    %t66 = inttoptr i64 %t64 to ptr
    %t65 = load i64, ptr %t66
    %t68 = icmp eq i64 %t65, 0
    %t67 = zext i1 %t68 to i32
    %t69 = icmp ne i32 %t67, 0
    br i1 %t69, label %release_skip26, label %release25
release25:
    %t70 = sub i64 %t65, 16
    %t72 = inttoptr i64 %t70 to ptr
    %t71 = load atomic i64, ptr %t72 monotonic, align 8
    %t74 = icmp sge i64 %t71, 536870912
    %t73 = zext i1 %t74 to i32
    %t75 = icmp ne i32 %t73, 0
    br i1 %t75, label %str_free_done30, label %str_rel_atomic31
str_rel_atomic31:
    %t76 = sub i64 %t65, 16
    %t77 = inttoptr i64 %t76 to ptr
    %t78 = load i64, ptr %t77, align 8
    %t79 = sub i64 %t78, 1
    store i64 %t79, ptr %t77, align 8
    %t81 = icmp sle i64 %t79, 0
    %t80 = zext i1 %t81 to i32
    %t82 = icmp ne i32 %t80, 0
    br i1 %t82, label %str_free28, label %str_free_skip29
str_free28:
    call void @nox_str_free_now(i64 %rt, i64 %t65)
    br label %str_free_done30
str_free_skip29:
    br label %str_free_done30
str_free_done30:
    br label %release_done27
release_skip26:
    br label %release_done27
release_done27:
    %t83 = sub i64 %rt, 24
    %t85 = inttoptr i64 %t83 to ptr
    %t84 = load i64, ptr %t85
    %t87 = icmp eq i64 %t84, 0
    %t86 = zext i1 %t87 to i32
    %t88 = icmp ne i32 %t86, 0
    br i1 %t88, label %cfree_slow32, label %cfree_fast33
cfree_fast33:
    %t89 = sub i64 %rt, 32
    %t91 = inttoptr i64 %t89 to ptr
    %t90 = load i64, ptr %t91
    %t92 = add i64 %t90, 24
    %t94 = inttoptr i64 %t92 to ptr
    %t93 = load i64, ptr %t94
    %t95 = sub i64 %p, 8
    %t96 = inttoptr i64 %t95 to ptr
    store i64 %t93, ptr %t96
    %t97 = inttoptr i64 %t92 to ptr
    store i64 %t95, ptr %t97
    br label %cfree_done34
cfree_slow32:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 80)
    br label %cfree_done34
cfree_done34:
    br label %release_done1
release_done1:
    ret void
}
define i32 @nox_build_Build_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 8
    %t1 = add i64 %b, 8
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @List_str_eq(i64 %rt, i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 16
    %t17 = add i64 %b, 16
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 24
    %t26 = add i64 %b, 24
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @Dict_str_eq(i64 %rt, i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    %t41 = add i64 %a, 32
    %t42 = add i64 %b, 32
    %t44 = inttoptr i64 %t41 to ptr
    %t43 = load i64, ptr %t44
    %t46 = inttoptr i64 %t42 to ptr
    %t45 = load i64, ptr %t46
    %t48 = icmp eq i64 %t43, 0
    %t47 = zext i1 %t48 to i32
    %t50 = icmp eq i64 %t45, 0
    %t49 = zext i1 %t50 to i32
    %t51 = or i32 %t47, %t49
    %t52 = icmp ne i32 %t51, 0
    br i1 %t52, label %eqcmp_nullcase8, label %eqcmp_rec9
eqcmp_nullcase8:
    %t53 = and i32 %t47, %t49
    %t54 = icmp ne i32 %t53, 0
    br i1 %t54, label %eqcmp_cont10, label %classeq_mismatch0
eqcmp_rec9:
    %t55 = call i32 @List_str_eq(i64 %rt, i64 %t43, i64 %t45)
    %t56 = icmp ne i32 %t55, 0
    br i1 %t56, label %eqcmp_cont10, label %classeq_mismatch0
eqcmp_cont10:
    %t57 = add i64 %a, 40
    %t58 = add i64 %b, 40
    %t60 = inttoptr i64 %t57 to ptr
    %t59 = load i64, ptr %t60
    %t62 = inttoptr i64 %t58 to ptr
    %t61 = load i64, ptr %t62
    %t64 = icmp eq i64 %t59, %t61
    %t63 = zext i1 %t64 to i32
    %t65 = icmp ne i32 %t63, 0
    br i1 %t65, label %eqcmp_cont11, label %classeq_mismatch0
eqcmp_cont11:
    %t66 = add i64 %a, 48
    %t67 = add i64 %b, 48
    %t69 = inttoptr i64 %t66 to ptr
    %t68 = load i64, ptr %t69
    %t71 = inttoptr i64 %t67 to ptr
    %t70 = load i64, ptr %t71
    %t73 = icmp eq i64 %t68, %t70
    %t72 = zext i1 %t73 to i32
    %t74 = icmp ne i32 %t72, 0
    br i1 %t74, label %eqcmp_cont12, label %classeq_mismatch0
eqcmp_cont12:
    %t75 = add i64 %a, 56
    %t76 = add i64 %b, 56
    %t78 = inttoptr i64 %t75 to ptr
    %t77 = load i64, ptr %t78
    %t80 = inttoptr i64 %t76 to ptr
    %t79 = load i64, ptr %t80
    %t82 = icmp eq i64 %t77, 0
    %t81 = zext i1 %t82 to i32
    %t84 = icmp eq i64 %t79, 0
    %t83 = zext i1 %t84 to i32
    %t85 = or i32 %t81, %t83
    %t86 = icmp ne i32 %t85, 0
    br i1 %t86, label %eqcmp_nullcase13, label %eqcmp_rec14
eqcmp_nullcase13:
    %t87 = and i32 %t81, %t83
    %t88 = icmp ne i32 %t87, 0
    br i1 %t88, label %eqcmp_cont15, label %classeq_mismatch0
eqcmp_rec14:
    %t89 = call i32 @nox_str_eq(i64 %t77, i64 %t79)
    %t90 = icmp ne i32 %t89, 0
    br i1 %t90, label %eqcmp_cont15, label %classeq_mismatch0
eqcmp_cont15:
    %t91 = add i64 %a, 64
    %t92 = add i64 %b, 64
    %t94 = inttoptr i64 %t91 to ptr
    %t93 = load i64, ptr %t94
    %t96 = inttoptr i64 %t92 to ptr
    %t95 = load i64, ptr %t96
    %t98 = icmp eq i64 %t93, 0
    %t97 = zext i1 %t98 to i32
    %t100 = icmp eq i64 %t95, 0
    %t99 = zext i1 %t100 to i32
    %t101 = or i32 %t97, %t99
    %t102 = icmp ne i32 %t101, 0
    br i1 %t102, label %eqcmp_nullcase16, label %eqcmp_rec17
eqcmp_nullcase16:
    %t103 = and i32 %t97, %t99
    %t104 = icmp ne i32 %t103, 0
    br i1 %t104, label %eqcmp_cont18, label %classeq_mismatch0
eqcmp_rec17:
    %t105 = call i32 @nox_str_eq(i64 %t93, i64 %t95)
    %t106 = icmp ne i32 %t105, 0
    br i1 %t106, label %eqcmp_cont18, label %classeq_mismatch0
eqcmp_cont18:
    %t107 = add i64 %a, 72
    %t108 = add i64 %b, 72
    %t110 = inttoptr i64 %t107 to ptr
    %t109 = load i64, ptr %t110
    %t112 = inttoptr i64 %t108 to ptr
    %t111 = load i64, ptr %t112
    %t114 = icmp eq i64 %t109, 0
    %t113 = zext i1 %t114 to i32
    %t116 = icmp eq i64 %t111, 0
    %t115 = zext i1 %t116 to i32
    %t117 = or i32 %t113, %t115
    %t118 = icmp ne i32 %t117, 0
    br i1 %t118, label %eqcmp_nullcase19, label %eqcmp_rec20
eqcmp_nullcase19:
    %t119 = and i32 %t113, %t115
    %t120 = icmp ne i32 %t119, 0
    br i1 %t120, label %eqcmp_cont21, label %classeq_mismatch0
eqcmp_rec20:
    %t121 = call i32 @nox_str_eq(i64 %t109, i64 %t111)
    %t122 = icmp ne i32 %t121, 0
    br i1 %t122, label %eqcmp_cont21, label %classeq_mismatch0
eqcmp_cont21:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @nox_build_Build_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @nox_build_Build_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 8
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    call void @List_str_release(i64 %rt, i64 %t1)
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t6 = add i64 %p, 24
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load i64, ptr %t8
    %t10 = icmp eq i64 %t7, 0
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %release_skip4, label %release3
release3:
    call void @nox_dict_release(i64 %rt, i64 %t7, i32 1, i32 1, i32 0)
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    %t12 = add i64 %p, 32
    %t14 = inttoptr i64 %t12 to ptr
    %t13 = load i64, ptr %t14
    %t16 = icmp eq i64 %t13, 0
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %release_skip7, label %release6
release6:
    call void @List_str_release(i64 %rt, i64 %t13)
    br label %release_done8
release_skip7:
    br label %release_done8
release_done8:
    %t18 = add i64 %p, 56
    %t20 = inttoptr i64 %t18 to ptr
    %t19 = load i64, ptr %t20
    %t22 = icmp eq i64 %t19, 0
    %t21 = zext i1 %t22 to i32
    %t23 = icmp ne i32 %t21, 0
    br i1 %t23, label %release_skip10, label %release9
release9:
    %t24 = sub i64 %t19, 16
    %t26 = inttoptr i64 %t24 to ptr
    %t25 = load atomic i64, ptr %t26 monotonic, align 8
    %t28 = icmp sge i64 %t25, 536870912
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %str_free_done14, label %str_rel_atomic15
str_rel_atomic15:
    %t30 = sub i64 %t19, 16
    %t31 = inttoptr i64 %t30 to ptr
    %t32 = load i64, ptr %t31, align 8
    %t33 = sub i64 %t32, 1
    store i64 %t33, ptr %t31, align 8
    %t35 = icmp sle i64 %t33, 0
    %t34 = zext i1 %t35 to i32
    %t36 = icmp ne i32 %t34, 0
    br i1 %t36, label %str_free12, label %str_free_skip13
str_free12:
    call void @nox_str_free_now(i64 %rt, i64 %t19)
    br label %str_free_done14
str_free_skip13:
    br label %str_free_done14
str_free_done14:
    br label %release_done11
release_skip10:
    br label %release_done11
release_done11:
    %t37 = add i64 %p, 64
    %t39 = inttoptr i64 %t37 to ptr
    %t38 = load i64, ptr %t39
    %t41 = icmp eq i64 %t38, 0
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %release_skip17, label %release16
release16:
    %t43 = sub i64 %t38, 16
    %t45 = inttoptr i64 %t43 to ptr
    %t44 = load atomic i64, ptr %t45 monotonic, align 8
    %t47 = icmp sge i64 %t44, 536870912
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %str_free_done21, label %str_rel_atomic22
str_rel_atomic22:
    %t49 = sub i64 %t38, 16
    %t50 = inttoptr i64 %t49 to ptr
    %t51 = load i64, ptr %t50, align 8
    %t52 = sub i64 %t51, 1
    store i64 %t52, ptr %t50, align 8
    %t54 = icmp sle i64 %t52, 0
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %str_free19, label %str_free_skip20
str_free19:
    call void @nox_str_free_now(i64 %rt, i64 %t38)
    br label %str_free_done21
str_free_skip20:
    br label %str_free_done21
str_free_done21:
    br label %release_done18
release_skip17:
    br label %release_done18
release_done18:
    %t56 = add i64 %p, 72
    %t58 = inttoptr i64 %t56 to ptr
    %t57 = load i64, ptr %t58
    %t60 = icmp eq i64 %t57, 0
    %t59 = zext i1 %t60 to i32
    %t61 = icmp ne i32 %t59, 0
    br i1 %t61, label %release_skip24, label %release23
release23:
    %t62 = sub i64 %t57, 16
    %t64 = inttoptr i64 %t62 to ptr
    %t63 = load atomic i64, ptr %t64 monotonic, align 8
    %t66 = icmp sge i64 %t63, 536870912
    %t65 = zext i1 %t66 to i32
    %t67 = icmp ne i32 %t65, 0
    br i1 %t67, label %str_free_done28, label %str_rel_atomic29
str_rel_atomic29:
    %t68 = sub i64 %t57, 16
    %t69 = inttoptr i64 %t68 to ptr
    %t70 = load i64, ptr %t69, align 8
    %t71 = sub i64 %t70, 1
    store i64 %t71, ptr %t69, align 8
    %t73 = icmp sle i64 %t71, 0
    %t72 = zext i1 %t73 to i32
    %t74 = icmp ne i32 %t72, 0
    br i1 %t74, label %str_free26, label %str_free_skip27
str_free26:
    call void @nox_str_free_now(i64 %rt, i64 %t57)
    br label %str_free_done28
str_free_skip27:
    br label %str_free_done28
str_free_done28:
    br label %release_done25
release_skip24:
    br label %release_done25
release_done25:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 80)
    ret void
}
define void @nox_build_Step___init__(i64 %rt, i64 %p_self, i64 %p_b, i64 %p_id) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_b, ptr %t3
    store i64 %p_id, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = load i64, ptr %t3
    %t9 = icmp eq i64 %t7, 0
    %t8 = zext i1 %t9 to i32
    %t10 = icmp ne i32 %t8, 0
    br i1 %t10, label %retain_skip1, label %retain0
retain0:
    %t11 = sub i64 %t7, 8
    %t12 = inttoptr i64 %t11 to ptr
    %t13 = load i64, ptr %t12, align 8
    %t14 = add i64 %t13, 1
    store i64 %t14, ptr %t12, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t15 = add i64 %t6, 8
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t18 = inttoptr i64 %t15 to ptr
    store i64 %t7, ptr %t18
    %t20 = icmp eq i64 %t16, 0
    %t19 = zext i1 %t20 to i32
    %t21 = icmp ne i32 %t19, 0
    br i1 %t21, label %release_skip4, label %release3
release3:
    call void @nox_build_Build_release(i64 %rt, i64 %t16)
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    %t22 = load i64, ptr %t1
    %t23 = load i64, ptr %t5
    %t24 = add i64 %t22, 16
    %t25 = inttoptr i64 %t24 to ptr
    store i64 %t23, ptr %t25
    br label %fn_end6
fn_end6:
    ret void
}
define i64 @nox_build_Step_depends_on(i64 %rt, i64 %p_self, i64 %p_other) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_other, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = add i64 %t4, 8
    %t7 = inttoptr i64 %t5 to ptr
    %t6 = load i64, ptr %t7
    %t8 = add i64 ptrtoint (ptr @str67 to i64), 16
    %t9 = load i64, ptr %t1
    %t10 = add i64 %t9, 16
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t13 = load i64, ptr %t3
    %t14 = add i64 %t13, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t17 = call i64 @nox_int_to_str(i64 %rt, i64 %t15)
    call void @nox_build_Build_edge(i64 %rt, i64 %t6, i64 %t8, i64 %t11, i64 %t17)
    %t19 = icmp eq i64 %t17, 0
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %release_skip1, label %release0
release0:
    %t21 = sub i64 %t17, 16
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load atomic i64, ptr %t23 monotonic, align 8
    %t25 = icmp sge i64 %t22, 536870912
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t27 = sub i64 %t17, 16
    %t28 = inttoptr i64 %t27 to ptr
    %t29 = load i64, ptr %t28, align 8
    %t30 = sub i64 %t29, 1
    store i64 %t30, ptr %t28, align 8
    %t32 = icmp sle i64 %t30, 0
    %t31 = zext i1 %t32 to i32
    %t33 = icmp ne i32 %t31, 0
    br i1 %t33, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t17)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t34 = sub i64 %rt, 48
    %t36 = inttoptr i64 %t34 to ptr
    %t37 = load i8, ptr %t36, !tbaa !8
    %t35 = zext i8 %t37 to i32
    %t38 = sub i64 %rt, 64
    %t40 = inttoptr i64 %t38 to ptr
    %t39 = load i64, ptr %t40, !tbaa !8
    %t41 = icmp ne i32 %t35, 0
    br i1 %t41, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t43 = icmp ne i64 %t39, 0
    %t42 = zext i1 %t43 to i32
    br label %exc_done9
exc_slow7:
    %t44 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t45 = phi i32 [ %t42, %exc_fast8 ], [ %t44, %exc_slow7 ]
    %t46 = icmp ne i32 %t45, 0
    br i1 %t46, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret i64 0
exc_continue11:
    %t47 = load i64, ptr %t1
    %t49 = icmp eq i64 %t47, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %retain_skip13, label %retain12
retain12:
    %t51 = sub i64 %t47, 8
    %t52 = inttoptr i64 %t51 to ptr
    %t53 = load i64, ptr %t52, align 8
    %t54 = add i64 %t53, 1
    store i64 %t54, ptr %t52, align 8
    br label %retain_done14
retain_skip13:
    br label %retain_done14
retain_done14:
    ret i64 %t47
after_return15:
    br label %fn_end16
fn_end16:
    ret i64 0
}
define void @nox_build_Step_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    call void @nox_cycle_forget(i64 %rt, i64 %p)
    %t8 = add i64 %p, 8
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    call void @nox_rc_release_enqueue_fixed(i64 %rt, i64 %t9, i64 ptrtoint (ptr @nox_build_Build_release to i64))
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t14 = sub i64 %rt, 24
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t18 = icmp eq i64 %t15, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %cfree_slow5, label %cfree_fast6
cfree_fast6:
    %t20 = sub i64 %rt, 32
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t23 = add i64 %t21, 8
    %t25 = inttoptr i64 %t23 to ptr
    %t24 = load i64, ptr %t25
    %t26 = sub i64 %p, 8
    %t27 = inttoptr i64 %t26 to ptr
    store i64 %t24, ptr %t27
    %t28 = inttoptr i64 %t23 to ptr
    store i64 %t26, ptr %t28
    br label %cfree_done7
cfree_slow5:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 24)
    br label %cfree_done7
cfree_done7:
    br label %release_done1
release_done1:
    ret void
}
define i32 @nox_build_Step_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 8
    %t1 = add i64 %b, 8
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_build_Build_eq(i64 %rt, i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 16
    %t17 = add i64 %b, 16
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @nox_build_Step_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 16)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 1, ptr %t1
    %t2 = add i64 %p, 8
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t0, 8
    %t6 = inttoptr i64 %t5 to ptr
    store i64 %t3, ptr %t6
    ret i64 %t0
}
define void @nox_build_Step_gc_free(i64 %rt, i64 %p) nounwind {
start:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 24)
    ret void
}
define void @nox_build_CSource___init__(i64 %rt, i64 %p_self, i64 %p_id) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_id, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = load i64, ptr %t3
    %t6 = add i64 %t4, 8
    %t7 = inttoptr i64 %t6 to ptr
    store i64 %t5, ptr %t7
    br label %fn_end0
fn_end0:
    ret void
}
define void @nox_build_CSource_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    %t8 = sub i64 %rt, 24
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %cfree_slow2, label %cfree_fast3
cfree_fast3:
    %t14 = sub i64 %rt, 32
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t17 = add i64 %t15, 8
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19
    %t20 = sub i64 %p, 8
    %t21 = inttoptr i64 %t20 to ptr
    store i64 %t18, ptr %t21
    %t22 = inttoptr i64 %t17 to ptr
    store i64 %t20, ptr %t22
    br label %cfree_done4
cfree_slow2:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 16)
    br label %cfree_done4
cfree_done4:
    br label %release_done1
release_done1:
    ret void
}
define i32 @nox_build_CSource_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 8
    %t1 = add i64 %b, 8
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, %t4
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %eqcmp_cont1, label %classeq_mismatch0
eqcmp_cont1:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @nox_build_CSource_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 0, ptr %t1
    ret i64 %t0
}
define void @nox_build_CSource_gc_free(i64 %rt, i64 %p) nounwind {
start:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 16)
    ret void
}
define void @nox_build_Module___init__(i64 %rt, i64 %p_self, i64 %p_b, i64 %p_id) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_b, ptr %t3
    store i64 %p_id, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = load i64, ptr %t3
    %t9 = icmp eq i64 %t7, 0
    %t8 = zext i1 %t9 to i32
    %t10 = icmp ne i32 %t8, 0
    br i1 %t10, label %retain_skip1, label %retain0
retain0:
    %t11 = sub i64 %t7, 8
    %t12 = inttoptr i64 %t11 to ptr
    %t13 = load i64, ptr %t12, align 8
    %t14 = add i64 %t13, 1
    store i64 %t14, ptr %t12, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t15 = add i64 %t6, 8
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t18 = inttoptr i64 %t15 to ptr
    store i64 %t7, ptr %t18
    %t20 = icmp eq i64 %t16, 0
    %t19 = zext i1 %t20 to i32
    %t21 = icmp ne i32 %t19, 0
    br i1 %t21, label %release_skip4, label %release3
release3:
    call void @nox_build_Build_release(i64 %rt, i64 %t16)
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    %t22 = load i64, ptr %t1
    %t23 = load i64, ptr %t5
    %t24 = add i64 %t22, 16
    %t25 = inttoptr i64 %t24 to ptr
    store i64 %t23, ptr %t25
    br label %fn_end6
fn_end6:
    ret void
}
define void @nox_build_Module_add_str(i64 %rt, i64 %p_self, i64 %p_key, i64 %p_value) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t16 = alloca [48 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_key, ptr %t3
    store i64 %p_value, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = add i64 %t6, 8
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    %t10 = add i64 ptrtoint (ptr @str68 to i64), 16
    %t11 = load i64, ptr %t1
    %t12 = add i64 %t11, 16
    %t14 = inttoptr i64 %t12 to ptr
    %t13 = load i64, ptr %t14
    %t17 = load i64, ptr %t3
    %t19 = ptrtoint ptr %t16 to i64
    %t18 = add i64 %t19, 0
    %t20 = inttoptr i64 %t18 to ptr
    store i64 0, ptr %t20
    %t22 = ptrtoint ptr %t16 to i64
    %t21 = add i64 %t22, 8
    %t23 = inttoptr i64 %t21 to ptr
    store i64 %t17, ptr %t23
    %t24 = add i64 ptrtoint (ptr @str69 to i64), 16
    %t26 = ptrtoint ptr %t16 to i64
    %t25 = add i64 %t26, 16
    %t27 = inttoptr i64 %t25 to ptr
    store i64 0, ptr %t27
    %t29 = ptrtoint ptr %t16 to i64
    %t28 = add i64 %t29, 24
    %t30 = inttoptr i64 %t28 to ptr
    store i64 %t24, ptr %t30
    %t31 = load i64, ptr %t5
    %t33 = ptrtoint ptr %t16 to i64
    %t32 = add i64 %t33, 32
    %t34 = inttoptr i64 %t32 to ptr
    store i64 0, ptr %t34
    %t36 = ptrtoint ptr %t16 to i64
    %t35 = add i64 %t36, 40
    %t37 = inttoptr i64 %t35 to ptr
    store i64 %t31, ptr %t37
    %t39 = ptrtoint ptr %t16 to i64
    %t38 = call i64 @nox_str_concat_n(i64 %rt, i64 %t39, i64 3)
    call void @nox_build_Build_edge(i64 %rt, i64 %t8, i64 %t10, i64 %t13, i64 %t38)
    %t41 = icmp eq i64 %t38, 0
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %release_skip1, label %release0
release0:
    %t43 = sub i64 %t38, 16
    %t45 = inttoptr i64 %t43 to ptr
    %t44 = load atomic i64, ptr %t45 monotonic, align 8
    %t47 = icmp sge i64 %t44, 536870912
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t49 = sub i64 %t38, 16
    %t50 = inttoptr i64 %t49 to ptr
    %t51 = load i64, ptr %t50, align 8
    %t52 = sub i64 %t51, 1
    store i64 %t52, ptr %t50, align 8
    %t54 = icmp sle i64 %t52, 0
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t38)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t56 = sub i64 %rt, 48
    %t58 = inttoptr i64 %t56 to ptr
    %t59 = load i8, ptr %t58, !tbaa !8
    %t57 = zext i8 %t59 to i32
    %t60 = sub i64 %rt, 64
    %t62 = inttoptr i64 %t60 to ptr
    %t61 = load i64, ptr %t62, !tbaa !8
    %t63 = icmp ne i32 %t57, 0
    br i1 %t63, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t65 = icmp ne i64 %t61, 0
    %t64 = zext i1 %t65 to i32
    br label %exc_done9
exc_slow7:
    %t66 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t67 = phi i32 [ %t64, %exc_fast8 ], [ %t66, %exc_slow7 ]
    %t68 = icmp ne i32 %t67, 0
    br i1 %t68, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret void
exc_continue11:
    br label %fn_end12
fn_end12:
    ret void
}
define void @nox_build_Module_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    call void @nox_cycle_forget(i64 %rt, i64 %p)
    %t8 = add i64 %p, 8
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    call void @nox_rc_release_enqueue_fixed(i64 %rt, i64 %t9, i64 ptrtoint (ptr @nox_build_Build_release to i64))
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t14 = sub i64 %rt, 24
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t18 = icmp eq i64 %t15, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %cfree_slow5, label %cfree_fast6
cfree_fast6:
    %t20 = sub i64 %rt, 32
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t23 = add i64 %t21, 8
    %t25 = inttoptr i64 %t23 to ptr
    %t24 = load i64, ptr %t25
    %t26 = sub i64 %p, 8
    %t27 = inttoptr i64 %t26 to ptr
    store i64 %t24, ptr %t27
    %t28 = inttoptr i64 %t23 to ptr
    store i64 %t26, ptr %t28
    br label %cfree_done7
cfree_slow5:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 24)
    br label %cfree_done7
cfree_done7:
    br label %release_done1
release_done1:
    ret void
}
define i32 @nox_build_Module_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 8
    %t1 = add i64 %b, 8
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_build_Build_eq(i64 %rt, i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 16
    %t17 = add i64 %b, 16
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @nox_build_Module_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 16)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 1, ptr %t1
    %t2 = add i64 %p, 8
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t0, 8
    %t6 = inttoptr i64 %t5 to ptr
    store i64 %t3, ptr %t6
    ret i64 %t0
}
define void @nox_build_Module_gc_free(i64 %rt, i64 %p) nounwind {
start:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 24)
    ret void
}
define void @nox_build_Generated___init__(i64 %rt, i64 %p_self, i64 %p_b, i64 %p_id, i64 %p_path) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_b, ptr %t3
    store i64 %p_id, ptr %t5
    store i64 %p_path, ptr %t7
    %t8 = load i64, ptr %t1
    %t9 = load i64, ptr %t3
    %t11 = icmp eq i64 %t9, 0
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %retain_skip1, label %retain0
retain0:
    %t13 = sub i64 %t9, 8
    %t14 = inttoptr i64 %t13 to ptr
    %t15 = load i64, ptr %t14, align 8
    %t16 = add i64 %t15, 1
    store i64 %t16, ptr %t14, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t17 = add i64 %t8, 8
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19
    %t20 = inttoptr i64 %t17 to ptr
    store i64 %t9, ptr %t20
    %t22 = icmp eq i64 %t18, 0
    %t21 = zext i1 %t22 to i32
    %t23 = icmp ne i32 %t21, 0
    br i1 %t23, label %release_skip4, label %release3
release3:
    call void @nox_build_Build_release(i64 %rt, i64 %t18)
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    %t24 = load i64, ptr %t1
    %t25 = load i64, ptr %t5
    %t26 = add i64 %t24, 16
    %t27 = inttoptr i64 %t26 to ptr
    store i64 %t25, ptr %t27
    %t28 = load i64, ptr %t1
    %t29 = load i64, ptr %t7
    %t31 = icmp eq i64 %t29, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %retain_skip7, label %retain6
retain6:
    %t33 = sub i64 %t29, 16
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load atomic i64, ptr %t35 monotonic, align 8
    %t37 = icmp sge i64 %t34, 536870912
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %retain_done8, label %retain_bump9
retain_bump9:
    %t39 = inttoptr i64 %t33 to ptr
    %t40 = load i64, ptr %t39, align 8
    %t41 = add i64 %t40, 1
    store i64 %t41, ptr %t39, align 8
    br label %retain_done8
retain_skip7:
    br label %retain_done8
retain_done8:
    %t42 = add i64 %t28, 24
    %t44 = inttoptr i64 %t42 to ptr
    %t43 = load i64, ptr %t44
    %t45 = inttoptr i64 %t42 to ptr
    store i64 %t29, ptr %t45
    %t47 = icmp eq i64 %t43, 0
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %release_skip11, label %release10
release10:
    %t49 = sub i64 %t43, 16
    %t51 = inttoptr i64 %t49 to ptr
    %t50 = load atomic i64, ptr %t51 monotonic, align 8
    %t53 = icmp sge i64 %t50, 536870912
    %t52 = zext i1 %t53 to i32
    %t54 = icmp ne i32 %t52, 0
    br i1 %t54, label %str_free_done15, label %str_rel_atomic16
str_rel_atomic16:
    %t55 = sub i64 %t43, 16
    %t56 = inttoptr i64 %t55 to ptr
    %t57 = load i64, ptr %t56, align 8
    %t58 = sub i64 %t57, 1
    store i64 %t58, ptr %t56, align 8
    %t60 = icmp sle i64 %t58, 0
    %t59 = zext i1 %t60 to i32
    %t61 = icmp ne i32 %t59, 0
    br i1 %t61, label %str_free13, label %str_free_skip14
str_free13:
    call void @nox_str_free_now(i64 %rt, i64 %t43)
    br label %str_free_done15
str_free_skip14:
    br label %str_free_done15
str_free_done15:
    br label %release_done12
release_skip11:
    br label %release_done12
release_done12:
    br label %fn_end17
fn_end17:
    ret void
}
define i64 @nox_build_Generated_step(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t12 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = add i64 %t2, 8
    %t5 = inttoptr i64 %t3 to ptr
    %t4 = load i64, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = add i64 %t6, 16
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    %t13 = sub i64 %rt, 24
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load i64, ptr %t15
    %t17 = icmp eq i64 %t14, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %calloc_slow0, label %calloc_chk1
calloc_chk1:
    %t19 = sub i64 %rt, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t22 = add i64 %t20, 8
    %t24 = inttoptr i64 %t22 to ptr
    %t23 = load i64, ptr %t24
    %t26 = icmp ne i64 %t23, 0
    %t25 = zext i1 %t26 to i32
    %t27 = icmp ne i32 %t25, 0
    br i1 %t27, label %calloc_pop2, label %calloc_slow0
calloc_pop2:
    %t29 = inttoptr i64 %t23 to ptr
    %t28 = load i64, ptr %t29
    %t30 = inttoptr i64 %t22 to ptr
    store i64 %t28, ptr %t30
    %t31 = inttoptr i64 %t23 to ptr
    store i64 1, ptr %t31
    %t32 = add i64 %t23, 8
    store i64 %t32, ptr %t12
    br label %calloc_done3
calloc_slow0:
    %t33 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t33, ptr %t12
    br label %calloc_done3
calloc_done3:
    %t34 = load i64, ptr %t12
    %t35 = inttoptr i64 %t34 to ptr
    store i64 6, ptr %t35
    %t36 = add i64 %t34, 8
    %t37 = inttoptr i64 %t36 to ptr
    store i64 0, ptr %t37
    %t38 = add i64 %t34, 16
    %t39 = inttoptr i64 %t38 to ptr
    store i64 0, ptr %t39
    %t40 = add i64 %t34, 8
    %t42 = icmp eq i64 %t4, 0
    %t41 = zext i1 %t42 to i32
    %t43 = icmp ne i32 %t41, 0
    br i1 %t43, label %retain_skip5, label %retain4
retain4:
    %t44 = sub i64 %t4, 8
    %t45 = inttoptr i64 %t44 to ptr
    %t46 = load i64, ptr %t45, align 8
    %t47 = add i64 %t46, 1
    store i64 %t47, ptr %t45, align 8
    br label %retain_done6
retain_skip5:
    br label %retain_done6
retain_done6:
    %t48 = inttoptr i64 %t40 to ptr
    store i64 %t4, ptr %t48
    %t49 = add i64 %t34, 16
    %t50 = inttoptr i64 %t49 to ptr
    store i64 %t8, ptr %t50
    ret i64 %t34
after_return7:
    br label %fn_end8
fn_end8:
    ret i64 0
}
define void @nox_build_Generated_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    call void @nox_cycle_forget(i64 %rt, i64 %p)
    %t8 = add i64 %p, 8
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    call void @nox_rc_release_enqueue_fixed(i64 %rt, i64 %t9, i64 ptrtoint (ptr @nox_build_Build_release to i64))
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t14 = add i64 %p, 24
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t18 = icmp eq i64 %t15, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %release_skip6, label %release5
release5:
    %t20 = sub i64 %t15, 16
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load atomic i64, ptr %t22 monotonic, align 8
    %t24 = icmp sge i64 %t21, 536870912
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %str_free_done10, label %str_rel_atomic11
str_rel_atomic11:
    %t26 = sub i64 %t15, 16
    %t27 = inttoptr i64 %t26 to ptr
    %t28 = load i64, ptr %t27, align 8
    %t29 = sub i64 %t28, 1
    store i64 %t29, ptr %t27, align 8
    %t31 = icmp sle i64 %t29, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %str_free8, label %str_free_skip9
str_free8:
    call void @nox_str_free_now(i64 %rt, i64 %t15)
    br label %str_free_done10
str_free_skip9:
    br label %str_free_done10
str_free_done10:
    br label %release_done7
release_skip6:
    br label %release_done7
release_done7:
    %t33 = sub i64 %rt, 24
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load i64, ptr %t35
    %t37 = icmp eq i64 %t34, 0
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %cfree_slow12, label %cfree_fast13
cfree_fast13:
    %t39 = sub i64 %rt, 32
    %t41 = inttoptr i64 %t39 to ptr
    %t40 = load i64, ptr %t41
    %t42 = add i64 %t40, 16
    %t44 = inttoptr i64 %t42 to ptr
    %t43 = load i64, ptr %t44
    %t45 = sub i64 %p, 8
    %t46 = inttoptr i64 %t45 to ptr
    store i64 %t43, ptr %t46
    %t47 = inttoptr i64 %t42 to ptr
    store i64 %t45, ptr %t47
    br label %cfree_done14
cfree_slow12:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 32)
    br label %cfree_done14
cfree_done14:
    br label %release_done1
release_done1:
    ret void
}
define i32 @nox_build_Generated_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 8
    %t1 = add i64 %b, 8
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_build_Build_eq(i64 %rt, i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 16
    %t17 = add i64 %b, 16
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    %t25 = add i64 %a, 24
    %t26 = add i64 %b, 24
    %t28 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t28
    %t30 = inttoptr i64 %t26 to ptr
    %t29 = load i64, ptr %t30
    %t32 = icmp eq i64 %t27, 0
    %t31 = zext i1 %t32 to i32
    %t34 = icmp eq i64 %t29, 0
    %t33 = zext i1 %t34 to i32
    %t35 = or i32 %t31, %t33
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %eqcmp_nullcase5, label %eqcmp_rec6
eqcmp_nullcase5:
    %t37 = and i32 %t31, %t33
    %t38 = icmp ne i32 %t37, 0
    br i1 %t38, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_rec6:
    %t39 = call i32 @nox_str_eq(i64 %t27, i64 %t29)
    %t40 = icmp ne i32 %t39, 0
    br i1 %t40, label %eqcmp_cont7, label %classeq_mismatch0
eqcmp_cont7:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @nox_build_Generated_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 16)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 1, ptr %t1
    %t2 = add i64 %p, 8
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t0, 8
    %t6 = inttoptr i64 %t5 to ptr
    store i64 %t3, ptr %t6
    ret i64 %t0
}
define void @nox_build_Generated_gc_free(i64 %rt, i64 %p) nounwind {
start:
    %t0 = add i64 %p, 24
    %t2 = inttoptr i64 %t0 to ptr
    %t1 = load i64, ptr %t2
    %t4 = icmp eq i64 %t1, 0
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %release_skip1, label %release0
release0:
    %t6 = sub i64 %t1, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load atomic i64, ptr %t8 monotonic, align 8
    %t10 = icmp sge i64 %t7, 536870912
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t12 = sub i64 %t1, 16
    %t13 = inttoptr i64 %t12 to ptr
    %t14 = load i64, ptr %t13, align 8
    %t15 = sub i64 %t14, 1
    store i64 %t15, ptr %t13, align 8
    %t17 = icmp sle i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t1)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 32)
    ret void
}
define void @nox_build_Artifact___init__(i64 %rt, i64 %p_self, i64 %p_b, i64 %p_id) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_b, ptr %t3
    store i64 %p_id, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = load i64, ptr %t3
    %t9 = icmp eq i64 %t7, 0
    %t8 = zext i1 %t9 to i32
    %t10 = icmp ne i32 %t8, 0
    br i1 %t10, label %retain_skip1, label %retain0
retain0:
    %t11 = sub i64 %t7, 8
    %t12 = inttoptr i64 %t11 to ptr
    %t13 = load i64, ptr %t12, align 8
    %t14 = add i64 %t13, 1
    store i64 %t14, ptr %t12, align 8
    br label %retain_done2
retain_skip1:
    br label %retain_done2
retain_done2:
    %t15 = add i64 %t6, 8
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t18 = inttoptr i64 %t15 to ptr
    store i64 %t7, ptr %t18
    %t20 = icmp eq i64 %t16, 0
    %t19 = zext i1 %t20 to i32
    %t21 = icmp ne i32 %t19, 0
    br i1 %t21, label %release_skip4, label %release3
release3:
    call void @nox_build_Build_release(i64 %rt, i64 %t16)
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    %t22 = load i64, ptr %t1
    %t23 = load i64, ptr %t5
    %t24 = add i64 %t22, 16
    %t25 = inttoptr i64 %t24 to ptr
    store i64 %t23, ptr %t25
    br label %fn_end6
fn_end6:
    ret void
}
define void @nox_build_Artifact_set_target(i64 %rt, i64 %p_self, i64 %p_target) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_target, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = add i64 %t4, 8
    %t7 = inttoptr i64 %t5 to ptr
    %t6 = load i64, ptr %t7
    %t8 = add i64 ptrtoint (ptr @str70 to i64), 16
    %t9 = load i64, ptr %t1
    %t10 = add i64 %t9, 16
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t13 = load i64, ptr %t3
    call void @nox_build_Build_edge(i64 %rt, i64 %t6, i64 %t8, i64 %t11, i64 %t13)
    %t14 = sub i64 %rt, 48
    %t16 = inttoptr i64 %t14 to ptr
    %t17 = load i8, ptr %t16, !tbaa !8
    %t15 = zext i8 %t17 to i32
    %t18 = sub i64 %rt, 64
    %t20 = inttoptr i64 %t18 to ptr
    %t19 = load i64, ptr %t20, !tbaa !8
    %t21 = icmp ne i32 %t15, 0
    br i1 %t21, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t23 = icmp ne i64 %t19, 0
    %t22 = zext i1 %t23 to i32
    br label %exc_done2
exc_slow0:
    %t24 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t25 = phi i32 [ %t22, %exc_fast1 ], [ %t24, %exc_slow0 ]
    %t26 = icmp ne i32 %t25, 0
    br i1 %t26, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    ret void
exc_continue4:
    br label %fn_end5
fn_end5:
    ret void
}
define void @nox_build_Artifact_set_optimize(i64 %rt, i64 %p_self, i64 %p_mode) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t70 = alloca [8 x i8], align 8
    %t118 = alloca [48 x i8], align 8
    %t144 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_mode, ptr %t3
    %t4 = load i64, ptr %t3
    %t5 = add i64 ptrtoint (ptr @str71 to i64), 16
    %t9 = inttoptr i64 %t4 to ptr
    %t10 = load i8, ptr %t9
    %t8 = zext i8 %t10 to i32
    %t12 = icmp ne i32 %t8, 114
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %streq_false2, label %streq_next4
streq_next4:
    %t14 = add i64 %t4, 1
    %t16 = inttoptr i64 %t14 to ptr
    %t17 = load i8, ptr %t16
    %t15 = zext i8 %t17 to i32
    %t19 = icmp ne i32 %t15, 101
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %streq_false2, label %streq_next5
streq_next5:
    %t21 = add i64 %t4, 2
    %t23 = inttoptr i64 %t21 to ptr
    %t24 = load i8, ptr %t23
    %t22 = zext i8 %t24 to i32
    %t26 = icmp ne i32 %t22, 108
    %t25 = zext i1 %t26 to i32
    %t27 = icmp ne i32 %t25, 0
    br i1 %t27, label %streq_false2, label %streq_next6
streq_next6:
    %t28 = add i64 %t4, 3
    %t30 = inttoptr i64 %t28 to ptr
    %t31 = load i8, ptr %t30
    %t29 = zext i8 %t31 to i32
    %t33 = icmp ne i32 %t29, 101
    %t32 = zext i1 %t33 to i32
    %t34 = icmp ne i32 %t32, 0
    br i1 %t34, label %streq_false2, label %streq_next7
streq_next7:
    %t35 = add i64 %t4, 4
    %t37 = inttoptr i64 %t35 to ptr
    %t38 = load i8, ptr %t37
    %t36 = zext i8 %t38 to i32
    %t40 = icmp ne i32 %t36, 97
    %t39 = zext i1 %t40 to i32
    %t41 = icmp ne i32 %t39, 0
    br i1 %t41, label %streq_false2, label %streq_next8
streq_next8:
    %t42 = add i64 %t4, 5
    %t44 = inttoptr i64 %t42 to ptr
    %t45 = load i8, ptr %t44
    %t43 = zext i8 %t45 to i32
    %t47 = icmp ne i32 %t43, 115
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %streq_false2, label %streq_next9
streq_next9:
    %t49 = add i64 %t4, 6
    %t51 = inttoptr i64 %t49 to ptr
    %t52 = load i8, ptr %t51
    %t50 = zext i8 %t52 to i32
    %t54 = icmp ne i32 %t50, 101
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %streq_false2, label %streq_next10
streq_next10:
    %t56 = sub i64 %t4, 8
    %t58 = inttoptr i64 %t56 to ptr
    %t57 = load i64, ptr %t58
    %t59 = and i64 %t57, 4503599627370495
    %t61 = icmp eq i64 %t59, 7
    %t60 = zext i1 %t61 to i32
    %t62 = icmp ne i32 %t60, 0
    br i1 %t62, label %streq_true1, label %streq_false2
streq_true1:
    store i64 1, ptr %t7
    br label %streq_join3
streq_false2:
    store i64 0, ptr %t7
    br label %streq_join3
streq_join3:
    %t63 = load i64, ptr %t7
    %t65 = icmp eq i64 %t63, 0
    %t64 = zext i1 %t65 to i32
    %t66 = icmp ne i32 %t64, 0
    br i1 %t66, label %logic_rhs11, label %logic_short12
logic_short12:
    br label %logic_done13
logic_rhs11:
    %t67 = load i64, ptr %t3
    %t68 = add i64 ptrtoint (ptr @str72 to i64), 16
    %t72 = inttoptr i64 %t67 to ptr
    %t73 = load i8, ptr %t72
    %t71 = zext i8 %t73 to i32
    %t75 = icmp ne i32 %t71, 100
    %t74 = zext i1 %t75 to i32
    %t76 = icmp ne i32 %t74, 0
    br i1 %t76, label %streq_false15, label %streq_next17
streq_next17:
    %t77 = add i64 %t67, 1
    %t79 = inttoptr i64 %t77 to ptr
    %t80 = load i8, ptr %t79
    %t78 = zext i8 %t80 to i32
    %t82 = icmp ne i32 %t78, 101
    %t81 = zext i1 %t82 to i32
    %t83 = icmp ne i32 %t81, 0
    br i1 %t83, label %streq_false15, label %streq_next18
streq_next18:
    %t84 = add i64 %t67, 2
    %t86 = inttoptr i64 %t84 to ptr
    %t87 = load i8, ptr %t86
    %t85 = zext i8 %t87 to i32
    %t89 = icmp ne i32 %t85, 98
    %t88 = zext i1 %t89 to i32
    %t90 = icmp ne i32 %t88, 0
    br i1 %t90, label %streq_false15, label %streq_next19
streq_next19:
    %t91 = add i64 %t67, 3
    %t93 = inttoptr i64 %t91 to ptr
    %t94 = load i8, ptr %t93
    %t92 = zext i8 %t94 to i32
    %t96 = icmp ne i32 %t92, 117
    %t95 = zext i1 %t96 to i32
    %t97 = icmp ne i32 %t95, 0
    br i1 %t97, label %streq_false15, label %streq_next20
streq_next20:
    %t98 = add i64 %t67, 4
    %t100 = inttoptr i64 %t98 to ptr
    %t101 = load i8, ptr %t100
    %t99 = zext i8 %t101 to i32
    %t103 = icmp ne i32 %t99, 103
    %t102 = zext i1 %t103 to i32
    %t104 = icmp ne i32 %t102, 0
    br i1 %t104, label %streq_false15, label %streq_next21
streq_next21:
    %t105 = sub i64 %t67, 8
    %t107 = inttoptr i64 %t105 to ptr
    %t106 = load i64, ptr %t107
    %t108 = and i64 %t106, 4503599627370495
    %t110 = icmp eq i64 %t108, 5
    %t109 = zext i1 %t110 to i32
    %t111 = icmp ne i32 %t109, 0
    br i1 %t111, label %streq_true14, label %streq_false15
streq_true14:
    store i64 1, ptr %t70
    br label %streq_join16
streq_false15:
    store i64 0, ptr %t70
    br label %streq_join16
streq_join16:
    %t112 = load i64, ptr %t70
    %t114 = icmp eq i64 %t112, 0
    %t113 = zext i1 %t114 to i32
    br label %logic_done13
logic_done13:
    %t115 = phi i32 [ 0, %logic_short12 ], [ %t113, %streq_join16 ]
    %t116 = icmp ne i32 %t115, 0
    br i1 %t116, label %if_then22, label %if_end0
if_then22:
    %t119 = add i64 ptrtoint (ptr @str73 to i64), 16
    %t121 = ptrtoint ptr %t118 to i64
    %t120 = add i64 %t121, 0
    %t122 = inttoptr i64 %t120 to ptr
    store i64 0, ptr %t122
    %t124 = ptrtoint ptr %t118 to i64
    %t123 = add i64 %t124, 8
    %t125 = inttoptr i64 %t123 to ptr
    store i64 %t119, ptr %t125
    %t126 = load i64, ptr %t3
    %t128 = ptrtoint ptr %t118 to i64
    %t127 = add i64 %t128, 16
    %t129 = inttoptr i64 %t127 to ptr
    store i64 0, ptr %t129
    %t131 = ptrtoint ptr %t118 to i64
    %t130 = add i64 %t131, 24
    %t132 = inttoptr i64 %t130 to ptr
    store i64 %t126, ptr %t132
    %t133 = add i64 ptrtoint (ptr @str74 to i64), 16
    %t135 = ptrtoint ptr %t118 to i64
    %t134 = add i64 %t135, 32
    %t136 = inttoptr i64 %t134 to ptr
    store i64 0, ptr %t136
    %t138 = ptrtoint ptr %t118 to i64
    %t137 = add i64 %t138, 40
    %t139 = inttoptr i64 %t137 to ptr
    store i64 %t133, ptr %t139
    %t141 = ptrtoint ptr %t118 to i64
    %t140 = call i64 @nox_str_concat_n(i64 %rt, i64 %t141, i64 3)
    %t145 = sub i64 %rt, 24
    %t147 = inttoptr i64 %t145 to ptr
    %t146 = load i64, ptr %t147
    %t149 = icmp eq i64 %t146, 0
    %t148 = zext i1 %t149 to i32
    %t150 = icmp ne i32 %t148, 0
    br i1 %t150, label %calloc_slow23, label %calloc_chk24
calloc_chk24:
    %t151 = sub i64 %rt, 32
    %t153 = inttoptr i64 %t151 to ptr
    %t152 = load i64, ptr %t153
    %t154 = add i64 %t152, 16
    %t156 = inttoptr i64 %t154 to ptr
    %t155 = load i64, ptr %t156
    %t158 = icmp ne i64 %t155, 0
    %t157 = zext i1 %t158 to i32
    %t159 = icmp ne i32 %t157, 0
    br i1 %t159, label %calloc_pop25, label %calloc_slow23
calloc_pop25:
    %t161 = inttoptr i64 %t155 to ptr
    %t160 = load i64, ptr %t161
    %t162 = inttoptr i64 %t154 to ptr
    store i64 %t160, ptr %t162
    %t163 = inttoptr i64 %t155 to ptr
    store i64 1, ptr %t163
    %t164 = add i64 %t155, 8
    store i64 %t164, ptr %t144
    br label %calloc_done26
calloc_slow23:
    %t165 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t165, ptr %t144
    br label %calloc_done26
calloc_done26:
    %t166 = load i64, ptr %t144
    %t167 = inttoptr i64 %t166 to ptr
    store i64 8, ptr %t167
    %t168 = add i64 %t166, 8
    %t169 = inttoptr i64 %t168 to ptr
    store i64 ptrtoint (ptr @nox_build_BuildError_vtable to i64), ptr %t169
    %t170 = add i64 %t166, 16
    %t171 = inttoptr i64 %t170 to ptr
    store i64 0, ptr %t171
    %t172 = add i64 %t166, 24
    %t173 = inttoptr i64 %t172 to ptr
    store i64 0, ptr %t173
    %t174 = add i64 %t166, 32
    %t175 = inttoptr i64 %t174 to ptr
    store i64 0, ptr %t175
    call void @Exception___init___c(i64 %rt, i64 %t166, i64 %t140)
    %t176 = call i32 @nox_exception_pending(i64 %rt)
    %t177 = icmp ne i32 %t176, 0
    br i1 %t177, label %ctor_init_failed27, label %ctor_init_cont28
ctor_init_failed27:
    %t179 = icmp eq i64 %t166, 0
    %t178 = zext i1 %t179 to i32
    %t180 = icmp ne i32 %t178, 0
    br i1 %t180, label %release_skip30, label %release29
release29:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t166)
    br label %release_done31
release_skip30:
    br label %release_done31
release_done31:
    br label %ctor_init_cont28
ctor_init_cont28:
    %t181 = sub i64 %rt, 48
    %t183 = inttoptr i64 %t181 to ptr
    %t184 = load i8, ptr %t183, !tbaa !8
    %t182 = zext i8 %t184 to i32
    %t185 = sub i64 %rt, 64
    %t187 = inttoptr i64 %t185 to ptr
    %t186 = load i64, ptr %t187, !tbaa !8
    %t188 = icmp ne i32 %t182, 0
    br i1 %t188, label %exc_slow32, label %exc_fast33
exc_fast33:
    %t190 = icmp ne i64 %t186, 0
    %t189 = zext i1 %t190 to i32
    br label %exc_done34
exc_slow32:
    %t191 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done34
exc_done34:
    %t192 = phi i32 [ %t189, %exc_fast33 ], [ %t191, %exc_slow32 ]
    %t193 = icmp ne i32 %t192, 0
    br i1 %t193, label %exc_propagate35, label %exc_continue36
exc_propagate35:
    ret void
exc_continue36:
    %t194 = add i64 %t166, 24
    %t195 = inttoptr i64 %t194 to ptr
    store i64 278, ptr %t195
    call void @nox_raise(i64 %rt, i64 %t166, i64 278)
    %t196 = sub i64 %rt, 48
    %t198 = inttoptr i64 %t196 to ptr
    %t199 = load i8, ptr %t198, !tbaa !8
    %t197 = zext i8 %t199 to i32
    %t200 = sub i64 %rt, 64
    %t202 = inttoptr i64 %t200 to ptr
    %t201 = load i64, ptr %t202, !tbaa !8
    %t203 = icmp ne i32 %t197, 0
    br i1 %t203, label %exc_slow37, label %exc_fast38
exc_fast38:
    %t205 = icmp ne i64 %t201, 0
    %t204 = zext i1 %t205 to i32
    br label %exc_done39
exc_slow37:
    %t206 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done39
exc_done39:
    %t207 = phi i32 [ %t204, %exc_fast38 ], [ %t206, %exc_slow37 ]
    %t208 = icmp ne i32 %t207, 0
    br i1 %t208, label %exc_propagate40, label %exc_continue41
exc_propagate40:
    ret void
exc_continue41:
    br label %if_end0
if_end0:
    %t209 = load i64, ptr %t1
    %t210 = add i64 %t209, 8
    %t212 = inttoptr i64 %t210 to ptr
    %t211 = load i64, ptr %t212
    %t213 = add i64 ptrtoint (ptr @str75 to i64), 16
    %t214 = load i64, ptr %t1
    %t215 = add i64 %t214, 16
    %t217 = inttoptr i64 %t215 to ptr
    %t216 = load i64, ptr %t217
    %t218 = load i64, ptr %t3
    call void @nox_build_Build_edge(i64 %rt, i64 %t211, i64 %t213, i64 %t216, i64 %t218)
    %t219 = sub i64 %rt, 48
    %t221 = inttoptr i64 %t219 to ptr
    %t222 = load i8, ptr %t221, !tbaa !8
    %t220 = zext i8 %t222 to i32
    %t223 = sub i64 %rt, 64
    %t225 = inttoptr i64 %t223 to ptr
    %t224 = load i64, ptr %t225, !tbaa !8
    %t226 = icmp ne i32 %t220, 0
    br i1 %t226, label %exc_slow42, label %exc_fast43
exc_fast43:
    %t228 = icmp ne i64 %t224, 0
    %t227 = zext i1 %t228 to i32
    br label %exc_done44
exc_slow42:
    %t229 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done44
exc_done44:
    %t230 = phi i32 [ %t227, %exc_fast43 ], [ %t229, %exc_slow42 ]
    %t231 = icmp ne i32 %t230, 0
    br i1 %t231, label %exc_propagate45, label %exc_continue46
exc_propagate45:
    ret void
exc_continue46:
    br label %fn_end47
fn_end47:
    ret void
}
define void @nox_build_Artifact_set_backend(i64 %rt, i64 %p_self, i64 %p_backend) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t49 = alloca [8 x i8], align 8
    %t83 = alloca [48 x i8], align 8
    %t109 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_backend, ptr %t3
    %t4 = load i64, ptr %t3
    %t5 = add i64 ptrtoint (ptr @str76 to i64), 16
    %t9 = inttoptr i64 %t4 to ptr
    %t10 = load i8, ptr %t9
    %t8 = zext i8 %t10 to i32
    %t12 = icmp ne i32 %t8, 108
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %streq_false2, label %streq_next4
streq_next4:
    %t14 = add i64 %t4, 1
    %t16 = inttoptr i64 %t14 to ptr
    %t17 = load i8, ptr %t16
    %t15 = zext i8 %t17 to i32
    %t19 = icmp ne i32 %t15, 108
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %streq_false2, label %streq_next5
streq_next5:
    %t21 = add i64 %t4, 2
    %t23 = inttoptr i64 %t21 to ptr
    %t24 = load i8, ptr %t23
    %t22 = zext i8 %t24 to i32
    %t26 = icmp ne i32 %t22, 118
    %t25 = zext i1 %t26 to i32
    %t27 = icmp ne i32 %t25, 0
    br i1 %t27, label %streq_false2, label %streq_next6
streq_next6:
    %t28 = add i64 %t4, 3
    %t30 = inttoptr i64 %t28 to ptr
    %t31 = load i8, ptr %t30
    %t29 = zext i8 %t31 to i32
    %t33 = icmp ne i32 %t29, 109
    %t32 = zext i1 %t33 to i32
    %t34 = icmp ne i32 %t32, 0
    br i1 %t34, label %streq_false2, label %streq_next7
streq_next7:
    %t35 = sub i64 %t4, 8
    %t37 = inttoptr i64 %t35 to ptr
    %t36 = load i64, ptr %t37
    %t38 = and i64 %t36, 4503599627370495
    %t40 = icmp eq i64 %t38, 4
    %t39 = zext i1 %t40 to i32
    %t41 = icmp ne i32 %t39, 0
    br i1 %t41, label %streq_true1, label %streq_false2
streq_true1:
    store i64 1, ptr %t7
    br label %streq_join3
streq_false2:
    store i64 0, ptr %t7
    br label %streq_join3
streq_join3:
    %t42 = load i64, ptr %t7
    %t44 = icmp eq i64 %t42, 0
    %t43 = zext i1 %t44 to i32
    %t45 = icmp ne i32 %t43, 0
    br i1 %t45, label %logic_rhs8, label %logic_short9
logic_short9:
    br label %logic_done10
logic_rhs8:
    %t46 = load i64, ptr %t3
    %t47 = add i64 ptrtoint (ptr @str77 to i64), 16
    %t51 = inttoptr i64 %t46 to ptr
    %t52 = load i8, ptr %t51
    %t50 = zext i8 %t52 to i32
    %t54 = icmp ne i32 %t50, 113
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %streq_false12, label %streq_next14
streq_next14:
    %t56 = add i64 %t46, 1
    %t58 = inttoptr i64 %t56 to ptr
    %t59 = load i8, ptr %t58
    %t57 = zext i8 %t59 to i32
    %t61 = icmp ne i32 %t57, 98
    %t60 = zext i1 %t61 to i32
    %t62 = icmp ne i32 %t60, 0
    br i1 %t62, label %streq_false12, label %streq_next15
streq_next15:
    %t63 = add i64 %t46, 2
    %t65 = inttoptr i64 %t63 to ptr
    %t66 = load i8, ptr %t65
    %t64 = zext i8 %t66 to i32
    %t68 = icmp ne i32 %t64, 101
    %t67 = zext i1 %t68 to i32
    %t69 = icmp ne i32 %t67, 0
    br i1 %t69, label %streq_false12, label %streq_next16
streq_next16:
    %t70 = sub i64 %t46, 8
    %t72 = inttoptr i64 %t70 to ptr
    %t71 = load i64, ptr %t72
    %t73 = and i64 %t71, 4503599627370495
    %t75 = icmp eq i64 %t73, 3
    %t74 = zext i1 %t75 to i32
    %t76 = icmp ne i32 %t74, 0
    br i1 %t76, label %streq_true11, label %streq_false12
streq_true11:
    store i64 1, ptr %t49
    br label %streq_join13
streq_false12:
    store i64 0, ptr %t49
    br label %streq_join13
streq_join13:
    %t77 = load i64, ptr %t49
    %t79 = icmp eq i64 %t77, 0
    %t78 = zext i1 %t79 to i32
    br label %logic_done10
logic_done10:
    %t80 = phi i32 [ 0, %logic_short9 ], [ %t78, %streq_join13 ]
    %t81 = icmp ne i32 %t80, 0
    br i1 %t81, label %if_then17, label %if_end0
if_then17:
    %t84 = add i64 ptrtoint (ptr @str78 to i64), 16
    %t86 = ptrtoint ptr %t83 to i64
    %t85 = add i64 %t86, 0
    %t87 = inttoptr i64 %t85 to ptr
    store i64 0, ptr %t87
    %t89 = ptrtoint ptr %t83 to i64
    %t88 = add i64 %t89, 8
    %t90 = inttoptr i64 %t88 to ptr
    store i64 %t84, ptr %t90
    %t91 = load i64, ptr %t3
    %t93 = ptrtoint ptr %t83 to i64
    %t92 = add i64 %t93, 16
    %t94 = inttoptr i64 %t92 to ptr
    store i64 0, ptr %t94
    %t96 = ptrtoint ptr %t83 to i64
    %t95 = add i64 %t96, 24
    %t97 = inttoptr i64 %t95 to ptr
    store i64 %t91, ptr %t97
    %t98 = add i64 ptrtoint (ptr @str79 to i64), 16
    %t100 = ptrtoint ptr %t83 to i64
    %t99 = add i64 %t100, 32
    %t101 = inttoptr i64 %t99 to ptr
    store i64 0, ptr %t101
    %t103 = ptrtoint ptr %t83 to i64
    %t102 = add i64 %t103, 40
    %t104 = inttoptr i64 %t102 to ptr
    store i64 %t98, ptr %t104
    %t106 = ptrtoint ptr %t83 to i64
    %t105 = call i64 @nox_str_concat_n(i64 %rt, i64 %t106, i64 3)
    %t110 = sub i64 %rt, 24
    %t112 = inttoptr i64 %t110 to ptr
    %t111 = load i64, ptr %t112
    %t114 = icmp eq i64 %t111, 0
    %t113 = zext i1 %t114 to i32
    %t115 = icmp ne i32 %t113, 0
    br i1 %t115, label %calloc_slow18, label %calloc_chk19
calloc_chk19:
    %t116 = sub i64 %rt, 32
    %t118 = inttoptr i64 %t116 to ptr
    %t117 = load i64, ptr %t118
    %t119 = add i64 %t117, 16
    %t121 = inttoptr i64 %t119 to ptr
    %t120 = load i64, ptr %t121
    %t123 = icmp ne i64 %t120, 0
    %t122 = zext i1 %t123 to i32
    %t124 = icmp ne i32 %t122, 0
    br i1 %t124, label %calloc_pop20, label %calloc_slow18
calloc_pop20:
    %t126 = inttoptr i64 %t120 to ptr
    %t125 = load i64, ptr %t126
    %t127 = inttoptr i64 %t119 to ptr
    store i64 %t125, ptr %t127
    %t128 = inttoptr i64 %t120 to ptr
    store i64 1, ptr %t128
    %t129 = add i64 %t120, 8
    store i64 %t129, ptr %t109
    br label %calloc_done21
calloc_slow18:
    %t130 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t130, ptr %t109
    br label %calloc_done21
calloc_done21:
    %t131 = load i64, ptr %t109
    %t132 = inttoptr i64 %t131 to ptr
    store i64 8, ptr %t132
    %t133 = add i64 %t131, 8
    %t134 = inttoptr i64 %t133 to ptr
    store i64 ptrtoint (ptr @nox_build_BuildError_vtable to i64), ptr %t134
    %t135 = add i64 %t131, 16
    %t136 = inttoptr i64 %t135 to ptr
    store i64 0, ptr %t136
    %t137 = add i64 %t131, 24
    %t138 = inttoptr i64 %t137 to ptr
    store i64 0, ptr %t138
    %t139 = add i64 %t131, 32
    %t140 = inttoptr i64 %t139 to ptr
    store i64 0, ptr %t140
    call void @Exception___init___c(i64 %rt, i64 %t131, i64 %t105)
    %t141 = call i32 @nox_exception_pending(i64 %rt)
    %t142 = icmp ne i32 %t141, 0
    br i1 %t142, label %ctor_init_failed22, label %ctor_init_cont23
ctor_init_failed22:
    %t144 = icmp eq i64 %t131, 0
    %t143 = zext i1 %t144 to i32
    %t145 = icmp ne i32 %t143, 0
    br i1 %t145, label %release_skip25, label %release24
release24:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t131)
    br label %release_done26
release_skip25:
    br label %release_done26
release_done26:
    br label %ctor_init_cont23
ctor_init_cont23:
    %t146 = sub i64 %rt, 48
    %t148 = inttoptr i64 %t146 to ptr
    %t149 = load i8, ptr %t148, !tbaa !8
    %t147 = zext i8 %t149 to i32
    %t150 = sub i64 %rt, 64
    %t152 = inttoptr i64 %t150 to ptr
    %t151 = load i64, ptr %t152, !tbaa !8
    %t153 = icmp ne i32 %t147, 0
    br i1 %t153, label %exc_slow27, label %exc_fast28
exc_fast28:
    %t155 = icmp ne i64 %t151, 0
    %t154 = zext i1 %t155 to i32
    br label %exc_done29
exc_slow27:
    %t156 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done29
exc_done29:
    %t157 = phi i32 [ %t154, %exc_fast28 ], [ %t156, %exc_slow27 ]
    %t158 = icmp ne i32 %t157, 0
    br i1 %t158, label %exc_propagate30, label %exc_continue31
exc_propagate30:
    ret void
exc_continue31:
    %t159 = add i64 %t131, 24
    %t160 = inttoptr i64 %t159 to ptr
    store i64 284, ptr %t160
    call void @nox_raise(i64 %rt, i64 %t131, i64 284)
    %t161 = sub i64 %rt, 48
    %t163 = inttoptr i64 %t161 to ptr
    %t164 = load i8, ptr %t163, !tbaa !8
    %t162 = zext i8 %t164 to i32
    %t165 = sub i64 %rt, 64
    %t167 = inttoptr i64 %t165 to ptr
    %t166 = load i64, ptr %t167, !tbaa !8
    %t168 = icmp ne i32 %t162, 0
    br i1 %t168, label %exc_slow32, label %exc_fast33
exc_fast33:
    %t170 = icmp ne i64 %t166, 0
    %t169 = zext i1 %t170 to i32
    br label %exc_done34
exc_slow32:
    %t171 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done34
exc_done34:
    %t172 = phi i32 [ %t169, %exc_fast33 ], [ %t171, %exc_slow32 ]
    %t173 = icmp ne i32 %t172, 0
    br i1 %t173, label %exc_propagate35, label %exc_continue36
exc_propagate35:
    ret void
exc_continue36:
    br label %if_end0
if_end0:
    %t174 = load i64, ptr %t1
    %t175 = add i64 %t174, 8
    %t177 = inttoptr i64 %t175 to ptr
    %t176 = load i64, ptr %t177
    %t178 = add i64 ptrtoint (ptr @str80 to i64), 16
    %t179 = load i64, ptr %t1
    %t180 = add i64 %t179, 16
    %t182 = inttoptr i64 %t180 to ptr
    %t181 = load i64, ptr %t182
    %t183 = load i64, ptr %t3
    call void @nox_build_Build_edge(i64 %rt, i64 %t176, i64 %t178, i64 %t181, i64 %t183)
    %t184 = sub i64 %rt, 48
    %t186 = inttoptr i64 %t184 to ptr
    %t187 = load i8, ptr %t186, !tbaa !8
    %t185 = zext i8 %t187 to i32
    %t188 = sub i64 %rt, 64
    %t190 = inttoptr i64 %t188 to ptr
    %t189 = load i64, ptr %t190, !tbaa !8
    %t191 = icmp ne i32 %t185, 0
    br i1 %t191, label %exc_slow37, label %exc_fast38
exc_fast38:
    %t193 = icmp ne i64 %t189, 0
    %t192 = zext i1 %t193 to i32
    br label %exc_done39
exc_slow37:
    %t194 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done39
exc_done39:
    %t195 = phi i32 [ %t192, %exc_fast38 ], [ %t194, %exc_slow37 ]
    %t196 = icmp ne i32 %t195, 0
    br i1 %t196, label %exc_propagate40, label %exc_continue41
exc_propagate40:
    ret void
exc_continue41:
    br label %fn_end42
fn_end42:
    ret void
}
define void @nox_build_Artifact_link(i64 %rt, i64 %p_self, i64 %p_c) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_c, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = add i64 %t4, 8
    %t7 = inttoptr i64 %t5 to ptr
    %t6 = load i64, ptr %t7
    %t8 = add i64 ptrtoint (ptr @str81 to i64), 16
    %t9 = load i64, ptr %t1
    %t10 = add i64 %t9, 16
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t13 = load i64, ptr %t3
    %t14 = add i64 %t13, 8
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t17 = call i64 @nox_int_to_str(i64 %rt, i64 %t15)
    call void @nox_build_Build_edge(i64 %rt, i64 %t6, i64 %t8, i64 %t11, i64 %t17)
    %t19 = icmp eq i64 %t17, 0
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %release_skip1, label %release0
release0:
    %t21 = sub i64 %t17, 16
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load atomic i64, ptr %t23 monotonic, align 8
    %t25 = icmp sge i64 %t22, 536870912
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t27 = sub i64 %t17, 16
    %t28 = inttoptr i64 %t27 to ptr
    %t29 = load i64, ptr %t28, align 8
    %t30 = sub i64 %t29, 1
    store i64 %t30, ptr %t28, align 8
    %t32 = icmp sle i64 %t30, 0
    %t31 = zext i1 %t32 to i32
    %t33 = icmp ne i32 %t31, 0
    br i1 %t33, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t17)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t34 = sub i64 %rt, 48
    %t36 = inttoptr i64 %t34 to ptr
    %t37 = load i8, ptr %t36, !tbaa !8
    %t35 = zext i8 %t37 to i32
    %t38 = sub i64 %rt, 64
    %t40 = inttoptr i64 %t38 to ptr
    %t39 = load i64, ptr %t40, !tbaa !8
    %t41 = icmp ne i32 %t35, 0
    br i1 %t41, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t43 = icmp ne i64 %t39, 0
    %t42 = zext i1 %t43 to i32
    br label %exc_done9
exc_slow7:
    %t44 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t45 = phi i32 [ %t42, %exc_fast8 ], [ %t44, %exc_slow7 ]
    %t46 = icmp ne i32 %t45, 0
    br i1 %t46, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret void
exc_continue11:
    br label %fn_end12
fn_end12:
    ret void
}
define void @nox_build_Artifact_link_system(i64 %rt, i64 %p_self, i64 %p_lib) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_lib, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = add i64 %t4, 8
    %t7 = inttoptr i64 %t5 to ptr
    %t6 = load i64, ptr %t7
    %t8 = add i64 ptrtoint (ptr @str82 to i64), 16
    %t9 = load i64, ptr %t1
    %t10 = add i64 %t9, 16
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t13 = load i64, ptr %t3
    call void @nox_build_Build_edge(i64 %rt, i64 %t6, i64 %t8, i64 %t11, i64 %t13)
    %t14 = sub i64 %rt, 48
    %t16 = inttoptr i64 %t14 to ptr
    %t17 = load i8, ptr %t16, !tbaa !8
    %t15 = zext i8 %t17 to i32
    %t18 = sub i64 %rt, 64
    %t20 = inttoptr i64 %t18 to ptr
    %t19 = load i64, ptr %t20, !tbaa !8
    %t21 = icmp ne i32 %t15, 0
    br i1 %t21, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t23 = icmp ne i64 %t19, 0
    %t22 = zext i1 %t23 to i32
    br label %exc_done2
exc_slow0:
    %t24 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t25 = phi i32 [ %t22, %exc_fast1 ], [ %t24, %exc_slow0 ]
    %t26 = icmp ne i32 %t25, 0
    br i1 %t26, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    ret void
exc_continue4:
    br label %fn_end5
fn_end5:
    ret void
}
define void @nox_build_Artifact_import_module(i64 %rt, i64 %p_self, i64 %p_m) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_m, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = add i64 %t4, 8
    %t7 = inttoptr i64 %t5 to ptr
    %t6 = load i64, ptr %t7
    %t8 = add i64 ptrtoint (ptr @str83 to i64), 16
    %t9 = load i64, ptr %t1
    %t10 = add i64 %t9, 16
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t13 = load i64, ptr %t3
    %t14 = add i64 %t13, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t17 = call i64 @nox_int_to_str(i64 %rt, i64 %t15)
    call void @nox_build_Build_edge(i64 %rt, i64 %t6, i64 %t8, i64 %t11, i64 %t17)
    %t19 = icmp eq i64 %t17, 0
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %release_skip1, label %release0
release0:
    %t21 = sub i64 %t17, 16
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load atomic i64, ptr %t23 monotonic, align 8
    %t25 = icmp sge i64 %t22, 536870912
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t27 = sub i64 %t17, 16
    %t28 = inttoptr i64 %t27 to ptr
    %t29 = load i64, ptr %t28, align 8
    %t30 = sub i64 %t29, 1
    store i64 %t30, ptr %t28, align 8
    %t32 = icmp sle i64 %t30, 0
    %t31 = zext i1 %t32 to i32
    %t33 = icmp ne i32 %t31, 0
    br i1 %t33, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t17)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t34 = sub i64 %rt, 48
    %t36 = inttoptr i64 %t34 to ptr
    %t37 = load i8, ptr %t36, !tbaa !8
    %t35 = zext i8 %t37 to i32
    %t38 = sub i64 %rt, 64
    %t40 = inttoptr i64 %t38 to ptr
    %t39 = load i64, ptr %t40, !tbaa !8
    %t41 = icmp ne i32 %t35, 0
    br i1 %t41, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t43 = icmp ne i64 %t39, 0
    %t42 = zext i1 %t43 to i32
    br label %exc_done9
exc_slow7:
    %t44 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t45 = phi i32 [ %t42, %exc_fast8 ], [ %t44, %exc_slow7 ]
    %t46 = icmp ne i32 %t45, 0
    br i1 %t46, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret void
exc_continue11:
    br label %fn_end12
fn_end12:
    ret void
}
define void @nox_build_Artifact_uses(i64 %rt, i64 %p_self, i64 %p_g) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_g, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = add i64 %t4, 8
    %t7 = inttoptr i64 %t5 to ptr
    %t6 = load i64, ptr %t7
    %t8 = add i64 ptrtoint (ptr @str84 to i64), 16
    %t9 = load i64, ptr %t1
    %t10 = add i64 %t9, 16
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t13 = load i64, ptr %t3
    %t14 = add i64 %t13, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t17 = call i64 @nox_int_to_str(i64 %rt, i64 %t15)
    call void @nox_build_Build_edge(i64 %rt, i64 %t6, i64 %t8, i64 %t11, i64 %t17)
    %t19 = icmp eq i64 %t17, 0
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %release_skip1, label %release0
release0:
    %t21 = sub i64 %t17, 16
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load atomic i64, ptr %t23 monotonic, align 8
    %t25 = icmp sge i64 %t22, 536870912
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t27 = sub i64 %t17, 16
    %t28 = inttoptr i64 %t27 to ptr
    %t29 = load i64, ptr %t28, align 8
    %t30 = sub i64 %t29, 1
    store i64 %t30, ptr %t28, align 8
    %t32 = icmp sle i64 %t30, 0
    %t31 = zext i1 %t32 to i32
    %t33 = icmp ne i32 %t31, 0
    br i1 %t33, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t17)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t34 = sub i64 %rt, 48
    %t36 = inttoptr i64 %t34 to ptr
    %t37 = load i8, ptr %t36, !tbaa !8
    %t35 = zext i8 %t37 to i32
    %t38 = sub i64 %rt, 64
    %t40 = inttoptr i64 %t38 to ptr
    %t39 = load i64, ptr %t40, !tbaa !8
    %t41 = icmp ne i32 %t35, 0
    br i1 %t41, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t43 = icmp ne i64 %t39, 0
    %t42 = zext i1 %t43 to i32
    br label %exc_done9
exc_slow7:
    %t44 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t45 = phi i32 [ %t42, %exc_fast8 ], [ %t44, %exc_slow7 ]
    %t46 = icmp ne i32 %t45, 0
    br i1 %t46, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret void
exc_continue11:
    br label %fn_end12
fn_end12:
    ret void
}
define i64 @nox_build_Artifact_step(i64 %rt, i64 %p_self) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t12 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = add i64 %t2, 8
    %t5 = inttoptr i64 %t3 to ptr
    %t4 = load i64, ptr %t5
    %t6 = load i64, ptr %t1
    %t7 = add i64 %t6, 16
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    %t13 = sub i64 %rt, 24
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load i64, ptr %t15
    %t17 = icmp eq i64 %t14, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %calloc_slow0, label %calloc_chk1
calloc_chk1:
    %t19 = sub i64 %rt, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t22 = add i64 %t20, 8
    %t24 = inttoptr i64 %t22 to ptr
    %t23 = load i64, ptr %t24
    %t26 = icmp ne i64 %t23, 0
    %t25 = zext i1 %t26 to i32
    %t27 = icmp ne i32 %t25, 0
    br i1 %t27, label %calloc_pop2, label %calloc_slow0
calloc_pop2:
    %t29 = inttoptr i64 %t23 to ptr
    %t28 = load i64, ptr %t29
    %t30 = inttoptr i64 %t22 to ptr
    store i64 %t28, ptr %t30
    %t31 = inttoptr i64 %t23 to ptr
    store i64 1, ptr %t31
    %t32 = add i64 %t23, 8
    store i64 %t32, ptr %t12
    br label %calloc_done3
calloc_slow0:
    %t33 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    store i64 %t33, ptr %t12
    br label %calloc_done3
calloc_done3:
    %t34 = load i64, ptr %t12
    %t35 = inttoptr i64 %t34 to ptr
    store i64 6, ptr %t35
    %t36 = add i64 %t34, 8
    %t37 = inttoptr i64 %t36 to ptr
    store i64 0, ptr %t37
    %t38 = add i64 %t34, 16
    %t39 = inttoptr i64 %t38 to ptr
    store i64 0, ptr %t39
    %t40 = add i64 %t34, 8
    %t42 = icmp eq i64 %t4, 0
    %t41 = zext i1 %t42 to i32
    %t43 = icmp ne i32 %t41, 0
    br i1 %t43, label %retain_skip5, label %retain4
retain4:
    %t44 = sub i64 %t4, 8
    %t45 = inttoptr i64 %t44 to ptr
    %t46 = load i64, ptr %t45, align 8
    %t47 = add i64 %t46, 1
    store i64 %t47, ptr %t45, align 8
    br label %retain_done6
retain_skip5:
    br label %retain_done6
retain_done6:
    %t48 = inttoptr i64 %t40 to ptr
    store i64 %t4, ptr %t48
    %t49 = add i64 %t34, 16
    %t50 = inttoptr i64 %t49 to ptr
    store i64 %t8, ptr %t50
    ret i64 %t34
after_return7:
    br label %fn_end8
fn_end8:
    ret i64 0
}
define void @nox_build_Artifact_release(i64 %rt, i64 %p) nounwind {
start:
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %release_free0, label %release_done1
release_free0:
    call void @nox_cycle_forget(i64 %rt, i64 %p)
    %t8 = add i64 %p, 8
    %t10 = inttoptr i64 %t8 to ptr
    %t9 = load i64, ptr %t10
    %t12 = icmp eq i64 %t9, 0
    %t11 = zext i1 %t12 to i32
    %t13 = icmp ne i32 %t11, 0
    br i1 %t13, label %release_skip3, label %release2
release2:
    call void @nox_rc_release_enqueue_fixed(i64 %rt, i64 %t9, i64 ptrtoint (ptr @nox_build_Build_release to i64))
    br label %release_done4
release_skip3:
    br label %release_done4
release_done4:
    %t14 = sub i64 %rt, 24
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t18 = icmp eq i64 %t15, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %cfree_slow5, label %cfree_fast6
cfree_fast6:
    %t20 = sub i64 %rt, 32
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t23 = add i64 %t21, 8
    %t25 = inttoptr i64 %t23 to ptr
    %t24 = load i64, ptr %t25
    %t26 = sub i64 %p, 8
    %t27 = inttoptr i64 %t26 to ptr
    store i64 %t24, ptr %t27
    %t28 = inttoptr i64 %t23 to ptr
    store i64 %t26, ptr %t28
    br label %cfree_done7
cfree_slow5:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 24)
    br label %cfree_done7
cfree_done7:
    br label %release_done1
release_done1:
    ret void
}
define i32 @nox_build_Artifact_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = add i64 %a, 8
    %t1 = add i64 %b, 8
    %t3 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t3
    %t5 = inttoptr i64 %t1 to ptr
    %t4 = load i64, ptr %t5
    %t7 = icmp eq i64 %t2, 0
    %t6 = zext i1 %t7 to i32
    %t9 = icmp eq i64 %t4, 0
    %t8 = zext i1 %t9 to i32
    %t10 = or i32 %t6, %t8
    %t11 = icmp ne i32 %t10, 0
    br i1 %t11, label %eqcmp_nullcase1, label %eqcmp_rec2
eqcmp_nullcase1:
    %t12 = and i32 %t6, %t8
    %t13 = icmp ne i32 %t12, 0
    br i1 %t13, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_rec2:
    %t14 = call i32 @nox_build_Build_eq(i64 %rt, i64 %t2, i64 %t4)
    %t15 = icmp ne i32 %t14, 0
    br i1 %t15, label %eqcmp_cont3, label %classeq_mismatch0
eqcmp_cont3:
    %t16 = add i64 %a, 16
    %t17 = add i64 %b, 16
    %t19 = inttoptr i64 %t16 to ptr
    %t18 = load i64, ptr %t19
    %t21 = inttoptr i64 %t17 to ptr
    %t20 = load i64, ptr %t21
    %t23 = icmp eq i64 %t18, %t20
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %eqcmp_cont4, label %classeq_mismatch0
eqcmp_cont4:
    ret i32 1
classeq_mismatch0:
    ret i32 0
}
define i64 @nox_build_Artifact_trace(i64 %rt, i64 %p) nounwind {
start:
    %t0 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 16)
    %t1 = inttoptr i64 %t0 to ptr
    store i64 1, ptr %t1
    %t2 = add i64 %p, 8
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t0, 8
    %t6 = inttoptr i64 %t5 to ptr
    store i64 %t3, ptr %t6
    ret i64 %t0
}
define void @nox_build_Artifact_gc_free(i64 %rt, i64 %p) nounwind {
start:
    call void @nox_rc_free_payload(i64 %rt, i64 %p, i64 24)
    ret void
}
define i64 @nox_trace_dispatch(i64 %rt, i64 %tag, i64 %p) nounwind {
start:
    %t1 = icmp eq i64 %tag, 1
    %t0 = zext i1 %t1 to i32
    %t2 = icmp ne i32 %t0, 0
    br i1 %t2, label %trace_case0, label %trace_next1
trace_case0:
    %t3 = call i64 @Exception_trace(i64 %rt, i64 %p)
    ret i64 %t3
trace_next1:
    %t5 = icmp eq i64 %tag, 19
    %t4 = zext i1 %t5 to i32
    %t6 = icmp ne i32 %t4, 0
    br i1 %t6, label %trace_case2, label %trace_next3
trace_case2:
    %t7 = call i64 @ValueError_trace(i64 %rt, i64 %p)
    ret i64 %t7
trace_next3:
    %t9 = icmp eq i64 %tag, 18
    %t8 = zext i1 %t9 to i32
    %t10 = icmp ne i32 %t8, 0
    br i1 %t10, label %trace_case4, label %trace_next5
trace_case4:
    %t11 = call i64 @IndexError_trace(i64 %rt, i64 %p)
    ret i64 %t11
trace_next5:
    %t13 = icmp eq i64 %tag, 17
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %trace_case6, label %trace_next7
trace_case6:
    %t15 = call i64 @RuntimeError_trace(i64 %rt, i64 %p)
    ret i64 %t15
trace_next7:
    %t17 = icmp eq i64 %tag, 16
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %trace_case8, label %trace_next9
trace_case8:
    %t19 = call i64 @AssertionError_trace(i64 %rt, i64 %p)
    ret i64 %t19
trace_next9:
    %t21 = icmp eq i64 %tag, 15
    %t20 = zext i1 %t21 to i32
    %t22 = icmp ne i32 %t20, 0
    br i1 %t22, label %trace_case10, label %trace_next11
trace_case10:
    %t23 = call i64 @ZeroDivisionError_trace(i64 %rt, i64 %p)
    ret i64 %t23
trace_next11:
    %t25 = icmp eq i64 %tag, 14
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %trace_case12, label %trace_next13
trace_case12:
    %t27 = call i64 @KeyError_trace(i64 %rt, i64 %p)
    ret i64 %t27
trace_next13:
    %t29 = icmp eq i64 %tag, 13
    %t28 = zext i1 %t29 to i32
    %t30 = icmp ne i32 %t28, 0
    br i1 %t30, label %trace_case14, label %trace_next15
trace_case14:
    %t31 = call i64 @StopIteration_trace(i64 %rt, i64 %p)
    ret i64 %t31
trace_next15:
    %t33 = icmp eq i64 %tag, 12
    %t32 = zext i1 %t33 to i32
    %t34 = icmp ne i32 %t32, 0
    br i1 %t34, label %trace_case16, label %trace_next17
trace_case16:
    %t35 = call i64 @GeneratorExit_trace(i64 %rt, i64 %p)
    ret i64 %t35
trace_next17:
    %t37 = icmp eq i64 %tag, 11
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %trace_case18, label %trace_next19
trace_case18:
    %t39 = call i64 @CancelledError_trace(i64 %rt, i64 %p)
    ret i64 %t39
trace_next19:
    %t41 = icmp eq i64 %tag, 10
    %t40 = zext i1 %t41 to i32
    %t42 = icmp ne i32 %t40, 0
    br i1 %t42, label %trace_case20, label %trace_next21
trace_case20:
    %t43 = call i64 @JsonValue_trace(i64 %rt, i64 %p)
    ret i64 %t43
trace_next21:
    %t45 = icmp eq i64 %tag, 9
    %t44 = zext i1 %t45 to i32
    %t46 = icmp ne i32 %t44, 0
    br i1 %t46, label %trace_case22, label %trace_next23
trace_case22:
    %t47 = call i64 @nox_os_OsError_trace(i64 %rt, i64 %p)
    ret i64 %t47
trace_next23:
    %t49 = icmp eq i64 %tag, 8
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %trace_case24, label %trace_next25
trace_case24:
    %t51 = call i64 @nox_build_BuildError_trace(i64 %rt, i64 %p)
    ret i64 %t51
trace_next25:
    %t53 = icmp eq i64 %tag, 7
    %t52 = zext i1 %t53 to i32
    %t54 = icmp ne i32 %t52, 0
    br i1 %t54, label %trace_case26, label %trace_next27
trace_case26:
    %t55 = call i64 @nox_build_Build_trace(i64 %rt, i64 %p)
    ret i64 %t55
trace_next27:
    %t57 = icmp eq i64 %tag, 6
    %t56 = zext i1 %t57 to i32
    %t58 = icmp ne i32 %t56, 0
    br i1 %t58, label %trace_case28, label %trace_next29
trace_case28:
    %t59 = call i64 @nox_build_Step_trace(i64 %rt, i64 %p)
    ret i64 %t59
trace_next29:
    %t61 = icmp eq i64 %tag, 5
    %t60 = zext i1 %t61 to i32
    %t62 = icmp ne i32 %t60, 0
    br i1 %t62, label %trace_case30, label %trace_next31
trace_case30:
    %t63 = call i64 @nox_build_CSource_trace(i64 %rt, i64 %p)
    ret i64 %t63
trace_next31:
    %t65 = icmp eq i64 %tag, 4
    %t64 = zext i1 %t65 to i32
    %t66 = icmp ne i32 %t64, 0
    br i1 %t66, label %trace_case32, label %trace_next33
trace_case32:
    %t67 = call i64 @nox_build_Module_trace(i64 %rt, i64 %p)
    ret i64 %t67
trace_next33:
    %t69 = icmp eq i64 %tag, 3
    %t68 = zext i1 %t69 to i32
    %t70 = icmp ne i32 %t68, 0
    br i1 %t70, label %trace_case34, label %trace_next35
trace_case34:
    %t71 = call i64 @nox_build_Generated_trace(i64 %rt, i64 %p)
    ret i64 %t71
trace_next35:
    %t73 = icmp eq i64 %tag, 2
    %t72 = zext i1 %t73 to i32
    %t74 = icmp ne i32 %t72, 0
    br i1 %t74, label %trace_case36, label %trace_next37
trace_case36:
    %t75 = call i64 @nox_build_Artifact_trace(i64 %rt, i64 %p)
    ret i64 %t75
trace_next37:
    %t76 = call i64 @nox_trace_buf_alloc(i64 %rt, i64 8)
    %t77 = inttoptr i64 %t76 to ptr
    store i64 0, ptr %t77
    ret i64 %t76
}
define void @nox_gc_free_dispatch(i64 %rt, i64 %tag, i64 %p) nounwind {
start:
    %t1 = icmp eq i64 %tag, 1
    %t0 = zext i1 %t1 to i32
    %t2 = icmp ne i32 %t0, 0
    br i1 %t2, label %gc_free_case0, label %gc_free_next1
gc_free_case0:
    call void @Exception_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next1:
    %t4 = icmp eq i64 %tag, 19
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %gc_free_case2, label %gc_free_next3
gc_free_case2:
    call void @ValueError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next3:
    %t7 = icmp eq i64 %tag, 18
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %gc_free_case4, label %gc_free_next5
gc_free_case4:
    call void @IndexError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next5:
    %t10 = icmp eq i64 %tag, 17
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %gc_free_case6, label %gc_free_next7
gc_free_case6:
    call void @RuntimeError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next7:
    %t13 = icmp eq i64 %tag, 16
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %gc_free_case8, label %gc_free_next9
gc_free_case8:
    call void @AssertionError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next9:
    %t16 = icmp eq i64 %tag, 15
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %gc_free_case10, label %gc_free_next11
gc_free_case10:
    call void @ZeroDivisionError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next11:
    %t19 = icmp eq i64 %tag, 14
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %gc_free_case12, label %gc_free_next13
gc_free_case12:
    call void @KeyError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next13:
    %t22 = icmp eq i64 %tag, 13
    %t21 = zext i1 %t22 to i32
    %t23 = icmp ne i32 %t21, 0
    br i1 %t23, label %gc_free_case14, label %gc_free_next15
gc_free_case14:
    call void @StopIteration_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next15:
    %t25 = icmp eq i64 %tag, 12
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %gc_free_case16, label %gc_free_next17
gc_free_case16:
    call void @GeneratorExit_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next17:
    %t28 = icmp eq i64 %tag, 11
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %gc_free_case18, label %gc_free_next19
gc_free_case18:
    call void @CancelledError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next19:
    %t31 = icmp eq i64 %tag, 10
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %gc_free_case20, label %gc_free_next21
gc_free_case20:
    call void @JsonValue_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next21:
    %t34 = icmp eq i64 %tag, 9
    %t33 = zext i1 %t34 to i32
    %t35 = icmp ne i32 %t33, 0
    br i1 %t35, label %gc_free_case22, label %gc_free_next23
gc_free_case22:
    call void @nox_os_OsError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next23:
    %t37 = icmp eq i64 %tag, 8
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %gc_free_case24, label %gc_free_next25
gc_free_case24:
    call void @nox_build_BuildError_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next25:
    %t40 = icmp eq i64 %tag, 7
    %t39 = zext i1 %t40 to i32
    %t41 = icmp ne i32 %t39, 0
    br i1 %t41, label %gc_free_case26, label %gc_free_next27
gc_free_case26:
    call void @nox_build_Build_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next27:
    %t43 = icmp eq i64 %tag, 6
    %t42 = zext i1 %t43 to i32
    %t44 = icmp ne i32 %t42, 0
    br i1 %t44, label %gc_free_case28, label %gc_free_next29
gc_free_case28:
    call void @nox_build_Step_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next29:
    %t46 = icmp eq i64 %tag, 5
    %t45 = zext i1 %t46 to i32
    %t47 = icmp ne i32 %t45, 0
    br i1 %t47, label %gc_free_case30, label %gc_free_next31
gc_free_case30:
    call void @nox_build_CSource_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next31:
    %t49 = icmp eq i64 %tag, 4
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %gc_free_case32, label %gc_free_next33
gc_free_case32:
    call void @nox_build_Module_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next33:
    %t52 = icmp eq i64 %tag, 3
    %t51 = zext i1 %t52 to i32
    %t53 = icmp ne i32 %t51, 0
    br i1 %t53, label %gc_free_case34, label %gc_free_next35
gc_free_case34:
    call void @nox_build_Generated_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next35:
    %t55 = icmp eq i64 %tag, 2
    %t54 = zext i1 %t55 to i32
    %t56 = icmp ne i32 %t54, 0
    br i1 %t56, label %gc_free_case36, label %gc_free_next37
gc_free_case36:
    call void @nox_build_Artifact_gc_free(i64 %rt, i64 %p)
    ret void
gc_free_next37:
    ret void
}
define void @nox_class_release_dispatch(i64 %rt, i64 %tag, i64 %p) nounwind {
start:
    %t1 = icmp eq i64 %tag, 1
    %t0 = zext i1 %t1 to i32
    %t2 = icmp ne i32 %t0, 0
    br i1 %t2, label %class_release_case0, label %class_release_next1
class_release_case0:
    call void @Exception_release(i64 %rt, i64 %p)
    ret void
class_release_next1:
    %t4 = icmp eq i64 %tag, 19
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %class_release_case2, label %class_release_next3
class_release_case2:
    call void @ValueError_release(i64 %rt, i64 %p)
    ret void
class_release_next3:
    %t7 = icmp eq i64 %tag, 18
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %class_release_case4, label %class_release_next5
class_release_case4:
    call void @IndexError_release(i64 %rt, i64 %p)
    ret void
class_release_next5:
    %t10 = icmp eq i64 %tag, 17
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %class_release_case6, label %class_release_next7
class_release_case6:
    call void @RuntimeError_release(i64 %rt, i64 %p)
    ret void
class_release_next7:
    %t13 = icmp eq i64 %tag, 16
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %class_release_case8, label %class_release_next9
class_release_case8:
    call void @AssertionError_release(i64 %rt, i64 %p)
    ret void
class_release_next9:
    %t16 = icmp eq i64 %tag, 15
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %class_release_case10, label %class_release_next11
class_release_case10:
    call void @ZeroDivisionError_release(i64 %rt, i64 %p)
    ret void
class_release_next11:
    %t19 = icmp eq i64 %tag, 14
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %class_release_case12, label %class_release_next13
class_release_case12:
    call void @KeyError_release(i64 %rt, i64 %p)
    ret void
class_release_next13:
    %t22 = icmp eq i64 %tag, 13
    %t21 = zext i1 %t22 to i32
    %t23 = icmp ne i32 %t21, 0
    br i1 %t23, label %class_release_case14, label %class_release_next15
class_release_case14:
    call void @StopIteration_release(i64 %rt, i64 %p)
    ret void
class_release_next15:
    %t25 = icmp eq i64 %tag, 12
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %class_release_case16, label %class_release_next17
class_release_case16:
    call void @GeneratorExit_release(i64 %rt, i64 %p)
    ret void
class_release_next17:
    %t28 = icmp eq i64 %tag, 11
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %class_release_case18, label %class_release_next19
class_release_case18:
    call void @CancelledError_release(i64 %rt, i64 %p)
    ret void
class_release_next19:
    %t31 = icmp eq i64 %tag, 10
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %class_release_case20, label %class_release_next21
class_release_case20:
    call void @JsonValue_release(i64 %rt, i64 %p)
    ret void
class_release_next21:
    %t34 = icmp eq i64 %tag, 9
    %t33 = zext i1 %t34 to i32
    %t35 = icmp ne i32 %t33, 0
    br i1 %t35, label %class_release_case22, label %class_release_next23
class_release_case22:
    call void @nox_os_OsError_release(i64 %rt, i64 %p)
    ret void
class_release_next23:
    %t37 = icmp eq i64 %tag, 8
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %class_release_case24, label %class_release_next25
class_release_case24:
    call void @nox_build_BuildError_release(i64 %rt, i64 %p)
    ret void
class_release_next25:
    %t40 = icmp eq i64 %tag, 7
    %t39 = zext i1 %t40 to i32
    %t41 = icmp ne i32 %t39, 0
    br i1 %t41, label %class_release_case26, label %class_release_next27
class_release_case26:
    call void @nox_build_Build_release(i64 %rt, i64 %p)
    ret void
class_release_next27:
    %t43 = icmp eq i64 %tag, 6
    %t42 = zext i1 %t43 to i32
    %t44 = icmp ne i32 %t42, 0
    br i1 %t44, label %class_release_case28, label %class_release_next29
class_release_case28:
    call void @nox_build_Step_release(i64 %rt, i64 %p)
    ret void
class_release_next29:
    %t46 = icmp eq i64 %tag, 5
    %t45 = zext i1 %t46 to i32
    %t47 = icmp ne i32 %t45, 0
    br i1 %t47, label %class_release_case30, label %class_release_next31
class_release_case30:
    call void @nox_build_CSource_release(i64 %rt, i64 %p)
    ret void
class_release_next31:
    %t49 = icmp eq i64 %tag, 4
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %class_release_case32, label %class_release_next33
class_release_case32:
    call void @nox_build_Module_release(i64 %rt, i64 %p)
    ret void
class_release_next33:
    %t52 = icmp eq i64 %tag, 3
    %t51 = zext i1 %t52 to i32
    %t53 = icmp ne i32 %t51, 0
    br i1 %t53, label %class_release_case34, label %class_release_next35
class_release_case34:
    call void @nox_build_Generated_release(i64 %rt, i64 %p)
    ret void
class_release_next35:
    %t55 = icmp eq i64 %tag, 2
    %t54 = zext i1 %t55 to i32
    %t56 = icmp ne i32 %t54, 0
    br i1 %t56, label %class_release_case36, label %class_release_next37
class_release_case36:
    call void @nox_build_Artifact_release(i64 %rt, i64 %p)
    ret void
class_release_next37:
    ret void
}
@__nox_classname_unknown = private unnamed_addr global [14 x i8] c"unknown class\00"
@__nox_classname_Exception = private unnamed_addr global [10 x i8] c"Exception\00"
@__nox_classname_ValueError = private unnamed_addr global [11 x i8] c"ValueError\00"
@__nox_classname_IndexError = private unnamed_addr global [11 x i8] c"IndexError\00"
@__nox_classname_RuntimeError = private unnamed_addr global [13 x i8] c"RuntimeError\00"
@__nox_classname_AssertionError = private unnamed_addr global [15 x i8] c"AssertionError\00"
@__nox_classname_ZeroDivisionError = private unnamed_addr global [18 x i8] c"ZeroDivisionError\00"
@__nox_classname_KeyError = private unnamed_addr global [9 x i8] c"KeyError\00"
@__nox_classname_StopIteration = private unnamed_addr global [14 x i8] c"StopIteration\00"
@__nox_classname_GeneratorExit = private unnamed_addr global [14 x i8] c"GeneratorExit\00"
@__nox_classname_CancelledError = private unnamed_addr global [15 x i8] c"CancelledError\00"
@__nox_classname_JsonValue = private unnamed_addr global [10 x i8] c"JsonValue\00"
@__nox_classname_nox_os_OsError = private unnamed_addr global [15 x i8] c"nox_os_OsError\00"
@__nox_classname_nox_build_BuildError = private unnamed_addr global [21 x i8] c"nox_build_BuildError\00"
@__nox_classname_nox_build_Build = private unnamed_addr global [16 x i8] c"nox_build_Build\00"
@__nox_classname_nox_build_Step = private unnamed_addr global [15 x i8] c"nox_build_Step\00"
@__nox_classname_nox_build_CSource = private unnamed_addr global [18 x i8] c"nox_build_CSource\00"
@__nox_classname_nox_build_Module = private unnamed_addr global [17 x i8] c"nox_build_Module\00"
@__nox_classname_nox_build_Generated = private unnamed_addr global [20 x i8] c"nox_build_Generated\00"
@__nox_classname_nox_build_Artifact = private unnamed_addr global [19 x i8] c"nox_build_Artifact\00"
define i64 @nox_class_name_dispatch(i64 %rt, i64 %tag, i64 %p) nounwind {
start:
    %t1 = icmp eq i64 %tag, 1
    %t0 = zext i1 %t1 to i32
    %t2 = icmp ne i32 %t0, 0
    br i1 %t2, label %class_name_case0, label %class_name_next1
class_name_case0:
    ret i64 ptrtoint (ptr @__nox_classname_Exception to i64)
class_name_next1:
    %t4 = icmp eq i64 %tag, 19
    %t3 = zext i1 %t4 to i32
    %t5 = icmp ne i32 %t3, 0
    br i1 %t5, label %class_name_case2, label %class_name_next3
class_name_case2:
    ret i64 ptrtoint (ptr @__nox_classname_ValueError to i64)
class_name_next3:
    %t7 = icmp eq i64 %tag, 18
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %class_name_case4, label %class_name_next5
class_name_case4:
    ret i64 ptrtoint (ptr @__nox_classname_IndexError to i64)
class_name_next5:
    %t10 = icmp eq i64 %tag, 17
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %class_name_case6, label %class_name_next7
class_name_case6:
    ret i64 ptrtoint (ptr @__nox_classname_RuntimeError to i64)
class_name_next7:
    %t13 = icmp eq i64 %tag, 16
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %class_name_case8, label %class_name_next9
class_name_case8:
    ret i64 ptrtoint (ptr @__nox_classname_AssertionError to i64)
class_name_next9:
    %t16 = icmp eq i64 %tag, 15
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %class_name_case10, label %class_name_next11
class_name_case10:
    ret i64 ptrtoint (ptr @__nox_classname_ZeroDivisionError to i64)
class_name_next11:
    %t19 = icmp eq i64 %tag, 14
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %class_name_case12, label %class_name_next13
class_name_case12:
    ret i64 ptrtoint (ptr @__nox_classname_KeyError to i64)
class_name_next13:
    %t22 = icmp eq i64 %tag, 13
    %t21 = zext i1 %t22 to i32
    %t23 = icmp ne i32 %t21, 0
    br i1 %t23, label %class_name_case14, label %class_name_next15
class_name_case14:
    ret i64 ptrtoint (ptr @__nox_classname_StopIteration to i64)
class_name_next15:
    %t25 = icmp eq i64 %tag, 12
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %class_name_case16, label %class_name_next17
class_name_case16:
    ret i64 ptrtoint (ptr @__nox_classname_GeneratorExit to i64)
class_name_next17:
    %t28 = icmp eq i64 %tag, 11
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %class_name_case18, label %class_name_next19
class_name_case18:
    ret i64 ptrtoint (ptr @__nox_classname_CancelledError to i64)
class_name_next19:
    %t31 = icmp eq i64 %tag, 10
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %class_name_case20, label %class_name_next21
class_name_case20:
    ret i64 ptrtoint (ptr @__nox_classname_JsonValue to i64)
class_name_next21:
    %t34 = icmp eq i64 %tag, 9
    %t33 = zext i1 %t34 to i32
    %t35 = icmp ne i32 %t33, 0
    br i1 %t35, label %class_name_case22, label %class_name_next23
class_name_case22:
    ret i64 ptrtoint (ptr @__nox_classname_nox_os_OsError to i64)
class_name_next23:
    %t37 = icmp eq i64 %tag, 8
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %class_name_case24, label %class_name_next25
class_name_case24:
    ret i64 ptrtoint (ptr @__nox_classname_nox_build_BuildError to i64)
class_name_next25:
    %t40 = icmp eq i64 %tag, 7
    %t39 = zext i1 %t40 to i32
    %t41 = icmp ne i32 %t39, 0
    br i1 %t41, label %class_name_case26, label %class_name_next27
class_name_case26:
    ret i64 ptrtoint (ptr @__nox_classname_nox_build_Build to i64)
class_name_next27:
    %t43 = icmp eq i64 %tag, 6
    %t42 = zext i1 %t43 to i32
    %t44 = icmp ne i32 %t42, 0
    br i1 %t44, label %class_name_case28, label %class_name_next29
class_name_case28:
    ret i64 ptrtoint (ptr @__nox_classname_nox_build_Step to i64)
class_name_next29:
    %t46 = icmp eq i64 %tag, 5
    %t45 = zext i1 %t46 to i32
    %t47 = icmp ne i32 %t45, 0
    br i1 %t47, label %class_name_case30, label %class_name_next31
class_name_case30:
    ret i64 ptrtoint (ptr @__nox_classname_nox_build_CSource to i64)
class_name_next31:
    %t49 = icmp eq i64 %tag, 4
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %class_name_case32, label %class_name_next33
class_name_case32:
    ret i64 ptrtoint (ptr @__nox_classname_nox_build_Module to i64)
class_name_next33:
    %t52 = icmp eq i64 %tag, 3
    %t51 = zext i1 %t52 to i32
    %t53 = icmp ne i32 %t51, 0
    br i1 %t53, label %class_name_case34, label %class_name_next35
class_name_case34:
    ret i64 ptrtoint (ptr @__nox_classname_nox_build_Generated to i64)
class_name_next35:
    %t55 = icmp eq i64 %tag, 2
    %t54 = zext i1 %t55 to i32
    %t56 = icmp ne i32 %t54, 0
    br i1 %t56, label %class_name_case36, label %class_name_next37
class_name_case36:
    ret i64 ptrtoint (ptr @__nox_classname_nox_build_Artifact to i64)
class_name_next37:
    ret i64 ptrtoint (ptr @__nox_classname_unknown to i64)
}
define void @nox_init_globals(i64 %rt) nounwind {
start:
    %t0 = call i64 @nox_alloc(i64 %rt, i64 8)
    call void @nox_globals_set(i64 %rt, i64 %t0)
    %t1 = add i64 ptrtoint (ptr @str85 to i64), 16
    %t2 = add i64 %t0, 0
    %t3 = inttoptr i64 %t2 to ptr
    store i64 %t1, ptr %t3
    ret void
}
define void @nox_globals_alloc(i64 %rt) nounwind {
start:
    %t0 = call i64 @nox_alloc(i64 %rt, i64 8)
    call void @nox_globals_set(i64 %rt, i64 %t0)
    ret void
}
define void @nox_deinit_globals(i64 %rt) nounwind {
start:
    %t0 = call i64 @nox_globals_get(i64 %rt)
    %t1 = add i64 %t0, 0
    %t3 = inttoptr i64 %t1 to ptr
    %t2 = load i64, ptr %t3
    %t5 = icmp eq i64 %t2, 0
    %t4 = zext i1 %t5 to i32
    %t6 = icmp ne i32 %t4, 0
    br i1 %t6, label %release_skip1, label %release0
release0:
    %t7 = sub i64 %t2, 16
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load atomic i64, ptr %t9 monotonic, align 8
    %t11 = icmp sge i64 %t8, 536870912
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t13 = sub i64 %t2, 16
    %t14 = inttoptr i64 %t13 to ptr
    %t15 = load i64, ptr %t14, align 8
    %t16 = sub i64 %t15, 1
    store i64 %t16, ptr %t14, align 8
    %t18 = icmp sle i64 %t16, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t2)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    call void @nox_free(i64 %rt, i64 %t0, i64 8)
    ret void
}
define i64 @nox_json_make_json_value(i64 %rt, i64 %p_kind, i32 %p_b, double %p_n, i64 %p_s, i64 %p_arr, i64 %p_keys, i64 %p_vals) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [4 x i8], align 4
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    %t23 = alloca [8 x i8], align 8
    store i64 %p_kind, ptr %t1
    store i32 %p_b, ptr %t3
    store double %p_n, ptr %t5
    store i64 %p_s, ptr %t7
    store i64 %p_arr, ptr %t9
    store i64 %p_keys, ptr %t11
    store i64 %p_vals, ptr %t13
    %t14 = load i64, ptr %t1
    %t15 = load i32, ptr %t3
    %t16 = load double, ptr %t5
    %t17 = load i64, ptr %t7
    %t18 = load i64, ptr %t9
    %t19 = load i64, ptr %t11
    %t20 = load i64, ptr %t13
    %t24 = sub i64 %rt, 24
    %t26 = inttoptr i64 %t24 to ptr
    %t25 = load i64, ptr %t26
    %t28 = icmp eq i64 %t25, 0
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %calloc_slow0, label %calloc_chk1
calloc_chk1:
    %t30 = sub i64 %rt, 32
    %t32 = inttoptr i64 %t30 to ptr
    %t31 = load i64, ptr %t32
    %t33 = add i64 %t31, 24
    %t35 = inttoptr i64 %t33 to ptr
    %t34 = load i64, ptr %t35
    %t37 = icmp ne i64 %t34, 0
    %t36 = zext i1 %t37 to i32
    %t38 = icmp ne i32 %t36, 0
    br i1 %t38, label %calloc_pop2, label %calloc_slow0
calloc_pop2:
    %t40 = inttoptr i64 %t34 to ptr
    %t39 = load i64, ptr %t40
    %t41 = inttoptr i64 %t33 to ptr
    store i64 %t39, ptr %t41
    %t42 = inttoptr i64 %t34 to ptr
    store i64 1, ptr %t42
    %t43 = add i64 %t34, 8
    store i64 %t43, ptr %t23
    br label %calloc_done3
calloc_slow0:
    %t44 = call i64 @nox_rc_alloc(i64 %rt, i64 80)
    store i64 %t44, ptr %t23
    br label %calloc_done3
calloc_done3:
    %t45 = load i64, ptr %t23
    %t46 = inttoptr i64 %t45 to ptr
    store i64 10, ptr %t46
    %t47 = add i64 %t45, 8
    %t48 = inttoptr i64 %t47 to ptr
    store i64 0, ptr %t48
    %t49 = add i64 %t45, 16
    %t50 = inttoptr i64 %t49 to ptr
    store i64 0, ptr %t50
    %t51 = add i64 %t45, 24
    %t52 = inttoptr i64 %t51 to ptr
    store i64 0, ptr %t52
    %t53 = add i64 %t45, 32
    %t54 = inttoptr i64 %t53 to ptr
    store i64 0, ptr %t54
    %t55 = add i64 %t45, 40
    %t56 = inttoptr i64 %t55 to ptr
    store i64 0, ptr %t56
    %t57 = add i64 %t45, 48
    %t58 = inttoptr i64 %t57 to ptr
    store i64 0, ptr %t58
    %t59 = add i64 %t45, 56
    %t60 = inttoptr i64 %t59 to ptr
    store i64 0, ptr %t60
    %t61 = add i64 %t45, 64
    %t62 = inttoptr i64 %t61 to ptr
    store i64 0, ptr %t62
    %t63 = add i64 %t45, 72
    %t64 = inttoptr i64 %t63 to ptr
    store i64 0, ptr %t64
    call void @JsonValue___init__(i64 %rt, i64 %t45, i64 %t14, i32 %t15, double %t16, i64 %t17, i64 %t18, i64 %t19, i64 %t20)
    ret i64 %t45
after_return4:
    br label %fn_end5
fn_end5:
    ret i64 0
}
define i64 @input(i64 %rt) nounwind {
start:
    %t0 = call i64 @nox_stdin_read_line_raw(i64 %rt)
    ret i64 %t0
after_return0:
    br label %fn_end1
fn_end1:
    ret i64 0
}
define i64 @nox_user_round(i64 %rt, double %p_x) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store double %p_x, ptr %t1
    %t2 = load double, ptr %t1
    %t3 = call double @nox_float_round_digits_raw(double %t2, i64 0)
    %t4 = fptosi double %t3 to i64
    ret i64 %t4
after_return0:
    br label %fn_end1
fn_end1:
    ret i64 0
}
define double @__nox_round_digits(i64 %rt, double %p_x, i64 %p_nd) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store double %p_x, ptr %t1
    store i64 %p_nd, ptr %t3
    %t4 = load double, ptr %t1
    %t5 = load i64, ptr %t3
    %t6 = call double @nox_float_round_digits_raw(double %t4, i64 %t5)
    ret double %t6
after_return0:
    br label %fn_end1
fn_end1:
    ret double 0.0
}
define i64 @__nox_format_int(i64 %rt, i64 %p_v, i64 %p_spec) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t14 = alloca [8 x i8], align 8
    store i64 %p_v, ptr %t1
    store i64 %p_spec, ptr %t3
    %t4 = load i64, ptr %t3
    %t5 = call i64 @nox_format_spec_check(i64 0, i64 %t4)
    %t7 = icmp eq i64 %t5, 0
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %if_then1, label %if_end0
if_then1:
    %t9 = add i64 ptrtoint (ptr @str86 to i64), 16
    %t10 = load i64, ptr %t3
    %t11 = call i64 @nox_str_concat(i64 %rt, i64 %t9, i64 %t10)
    %t15 = sub i64 %rt, 24
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t19 = icmp eq i64 %t16, 0
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %calloc_slow2, label %calloc_chk3
calloc_chk3:
    %t21 = sub i64 %rt, 32
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load i64, ptr %t23
    %t24 = add i64 %t22, 16
    %t26 = inttoptr i64 %t24 to ptr
    %t25 = load i64, ptr %t26
    %t28 = icmp ne i64 %t25, 0
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %calloc_pop4, label %calloc_slow2
calloc_pop4:
    %t31 = inttoptr i64 %t25 to ptr
    %t30 = load i64, ptr %t31
    %t32 = inttoptr i64 %t24 to ptr
    store i64 %t30, ptr %t32
    %t33 = inttoptr i64 %t25 to ptr
    store i64 1, ptr %t33
    %t34 = add i64 %t25, 8
    store i64 %t34, ptr %t14
    br label %calloc_done5
calloc_slow2:
    %t35 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t35, ptr %t14
    br label %calloc_done5
calloc_done5:
    %t36 = load i64, ptr %t14
    %t37 = inttoptr i64 %t36 to ptr
    store i64 19, ptr %t37
    %t38 = add i64 %t36, 8
    %t39 = inttoptr i64 %t38 to ptr
    store i64 ptrtoint (ptr @ValueError_vtable to i64), ptr %t39
    %t40 = add i64 %t36, 16
    %t41 = inttoptr i64 %t40 to ptr
    store i64 0, ptr %t41
    %t42 = add i64 %t36, 24
    %t43 = inttoptr i64 %t42 to ptr
    store i64 0, ptr %t43
    %t44 = add i64 %t36, 32
    %t45 = inttoptr i64 %t44 to ptr
    store i64 0, ptr %t45
    call void @Exception___init___c(i64 %rt, i64 %t36, i64 %t11)
    %t46 = call i32 @nox_exception_pending(i64 %rt)
    %t47 = icmp ne i32 %t46, 0
    br i1 %t47, label %ctor_init_failed6, label %ctor_init_cont7
ctor_init_failed6:
    %t49 = icmp eq i64 %t36, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %release_skip9, label %release8
release8:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t36)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    br label %ctor_init_cont7
ctor_init_cont7:
    %t51 = sub i64 %rt, 48
    %t53 = inttoptr i64 %t51 to ptr
    %t54 = load i8, ptr %t53, !tbaa !8
    %t52 = zext i8 %t54 to i32
    %t55 = sub i64 %rt, 64
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57, !tbaa !8
    %t58 = icmp ne i32 %t52, 0
    br i1 %t58, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t60 = icmp ne i64 %t56, 0
    %t59 = zext i1 %t60 to i32
    br label %exc_done13
exc_slow11:
    %t61 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t62 = phi i32 [ %t59, %exc_fast12 ], [ %t61, %exc_slow11 ]
    %t63 = icmp ne i32 %t62, 0
    br i1 %t63, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret i64 0
exc_continue15:
    %t64 = add i64 %t36, 24
    %t65 = inttoptr i64 %t64 to ptr
    store i64 478, ptr %t65
    call void @nox_raise(i64 %rt, i64 %t36, i64 478)
    %t66 = sub i64 %rt, 48
    %t68 = inttoptr i64 %t66 to ptr
    %t69 = load i8, ptr %t68, !tbaa !8
    %t67 = zext i8 %t69 to i32
    %t70 = sub i64 %rt, 64
    %t72 = inttoptr i64 %t70 to ptr
    %t71 = load i64, ptr %t72, !tbaa !8
    %t73 = icmp ne i32 %t67, 0
    br i1 %t73, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t75 = icmp ne i64 %t71, 0
    %t74 = zext i1 %t75 to i32
    br label %exc_done18
exc_slow16:
    %t76 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t77 = phi i32 [ %t74, %exc_fast17 ], [ %t76, %exc_slow16 ]
    %t78 = icmp ne i32 %t77, 0
    br i1 %t78, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret i64 0
exc_continue20:
    br label %if_end0
if_end0:
    %t79 = load i64, ptr %t1
    %t80 = load i64, ptr %t3
    %t81 = call i64 @nox_format_int_raw(i64 %rt, i64 %t79, i64 %t80)
    ret i64 %t81
after_return21:
    br label %fn_end22
fn_end22:
    ret i64 0
}
define i64 @__nox_format_float(i64 %rt, double %p_v, i64 %p_spec) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t14 = alloca [8 x i8], align 8
    store double %p_v, ptr %t1
    store i64 %p_spec, ptr %t3
    %t4 = load i64, ptr %t3
    %t5 = call i64 @nox_format_spec_check(i64 1, i64 %t4)
    %t7 = icmp eq i64 %t5, 0
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %if_then1, label %if_end0
if_then1:
    %t9 = add i64 ptrtoint (ptr @str87 to i64), 16
    %t10 = load i64, ptr %t3
    %t11 = call i64 @nox_str_concat(i64 %rt, i64 %t9, i64 %t10)
    %t15 = sub i64 %rt, 24
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t19 = icmp eq i64 %t16, 0
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %calloc_slow2, label %calloc_chk3
calloc_chk3:
    %t21 = sub i64 %rt, 32
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load i64, ptr %t23
    %t24 = add i64 %t22, 16
    %t26 = inttoptr i64 %t24 to ptr
    %t25 = load i64, ptr %t26
    %t28 = icmp ne i64 %t25, 0
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %calloc_pop4, label %calloc_slow2
calloc_pop4:
    %t31 = inttoptr i64 %t25 to ptr
    %t30 = load i64, ptr %t31
    %t32 = inttoptr i64 %t24 to ptr
    store i64 %t30, ptr %t32
    %t33 = inttoptr i64 %t25 to ptr
    store i64 1, ptr %t33
    %t34 = add i64 %t25, 8
    store i64 %t34, ptr %t14
    br label %calloc_done5
calloc_slow2:
    %t35 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t35, ptr %t14
    br label %calloc_done5
calloc_done5:
    %t36 = load i64, ptr %t14
    %t37 = inttoptr i64 %t36 to ptr
    store i64 19, ptr %t37
    %t38 = add i64 %t36, 8
    %t39 = inttoptr i64 %t38 to ptr
    store i64 ptrtoint (ptr @ValueError_vtable to i64), ptr %t39
    %t40 = add i64 %t36, 16
    %t41 = inttoptr i64 %t40 to ptr
    store i64 0, ptr %t41
    %t42 = add i64 %t36, 24
    %t43 = inttoptr i64 %t42 to ptr
    store i64 0, ptr %t43
    %t44 = add i64 %t36, 32
    %t45 = inttoptr i64 %t44 to ptr
    store i64 0, ptr %t45
    call void @Exception___init___c(i64 %rt, i64 %t36, i64 %t11)
    %t46 = call i32 @nox_exception_pending(i64 %rt)
    %t47 = icmp ne i32 %t46, 0
    br i1 %t47, label %ctor_init_failed6, label %ctor_init_cont7
ctor_init_failed6:
    %t49 = icmp eq i64 %t36, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %release_skip9, label %release8
release8:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t36)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    br label %ctor_init_cont7
ctor_init_cont7:
    %t51 = sub i64 %rt, 48
    %t53 = inttoptr i64 %t51 to ptr
    %t54 = load i8, ptr %t53, !tbaa !8
    %t52 = zext i8 %t54 to i32
    %t55 = sub i64 %rt, 64
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57, !tbaa !8
    %t58 = icmp ne i32 %t52, 0
    br i1 %t58, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t60 = icmp ne i64 %t56, 0
    %t59 = zext i1 %t60 to i32
    br label %exc_done13
exc_slow11:
    %t61 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t62 = phi i32 [ %t59, %exc_fast12 ], [ %t61, %exc_slow11 ]
    %t63 = icmp ne i32 %t62, 0
    br i1 %t63, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret i64 0
exc_continue15:
    %t64 = add i64 %t36, 24
    %t65 = inttoptr i64 %t64 to ptr
    store i64 483, ptr %t65
    call void @nox_raise(i64 %rt, i64 %t36, i64 483)
    %t66 = sub i64 %rt, 48
    %t68 = inttoptr i64 %t66 to ptr
    %t69 = load i8, ptr %t68, !tbaa !8
    %t67 = zext i8 %t69 to i32
    %t70 = sub i64 %rt, 64
    %t72 = inttoptr i64 %t70 to ptr
    %t71 = load i64, ptr %t72, !tbaa !8
    %t73 = icmp ne i32 %t67, 0
    br i1 %t73, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t75 = icmp ne i64 %t71, 0
    %t74 = zext i1 %t75 to i32
    br label %exc_done18
exc_slow16:
    %t76 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t77 = phi i32 [ %t74, %exc_fast17 ], [ %t76, %exc_slow16 ]
    %t78 = icmp ne i32 %t77, 0
    br i1 %t78, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret i64 0
exc_continue20:
    br label %if_end0
if_end0:
    %t79 = load double, ptr %t1
    %t80 = load i64, ptr %t3
    %t81 = call i64 @nox_format_float_raw(i64 %rt, double %t79, i64 %t80)
    ret i64 %t81
after_return21:
    br label %fn_end22
fn_end22:
    ret i64 0
}
define i64 @__nox_format_str(i64 %rt, i64 %p_v, i64 %p_spec) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t14 = alloca [8 x i8], align 8
    store i64 %p_v, ptr %t1
    store i64 %p_spec, ptr %t3
    %t4 = load i64, ptr %t3
    %t5 = call i64 @nox_format_spec_check(i64 2, i64 %t4)
    %t7 = icmp eq i64 %t5, 0
    %t6 = zext i1 %t7 to i32
    %t8 = icmp ne i32 %t6, 0
    br i1 %t8, label %if_then1, label %if_end0
if_then1:
    %t9 = add i64 ptrtoint (ptr @str88 to i64), 16
    %t10 = load i64, ptr %t3
    %t11 = call i64 @nox_str_concat(i64 %rt, i64 %t9, i64 %t10)
    %t15 = sub i64 %rt, 24
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t19 = icmp eq i64 %t16, 0
    %t18 = zext i1 %t19 to i32
    %t20 = icmp ne i32 %t18, 0
    br i1 %t20, label %calloc_slow2, label %calloc_chk3
calloc_chk3:
    %t21 = sub i64 %rt, 32
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load i64, ptr %t23
    %t24 = add i64 %t22, 16
    %t26 = inttoptr i64 %t24 to ptr
    %t25 = load i64, ptr %t26
    %t28 = icmp ne i64 %t25, 0
    %t27 = zext i1 %t28 to i32
    %t29 = icmp ne i32 %t27, 0
    br i1 %t29, label %calloc_pop4, label %calloc_slow2
calloc_pop4:
    %t31 = inttoptr i64 %t25 to ptr
    %t30 = load i64, ptr %t31
    %t32 = inttoptr i64 %t24 to ptr
    store i64 %t30, ptr %t32
    %t33 = inttoptr i64 %t25 to ptr
    store i64 1, ptr %t33
    %t34 = add i64 %t25, 8
    store i64 %t34, ptr %t14
    br label %calloc_done5
calloc_slow2:
    %t35 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t35, ptr %t14
    br label %calloc_done5
calloc_done5:
    %t36 = load i64, ptr %t14
    %t37 = inttoptr i64 %t36 to ptr
    store i64 19, ptr %t37
    %t38 = add i64 %t36, 8
    %t39 = inttoptr i64 %t38 to ptr
    store i64 ptrtoint (ptr @ValueError_vtable to i64), ptr %t39
    %t40 = add i64 %t36, 16
    %t41 = inttoptr i64 %t40 to ptr
    store i64 0, ptr %t41
    %t42 = add i64 %t36, 24
    %t43 = inttoptr i64 %t42 to ptr
    store i64 0, ptr %t43
    %t44 = add i64 %t36, 32
    %t45 = inttoptr i64 %t44 to ptr
    store i64 0, ptr %t45
    call void @Exception___init___c(i64 %rt, i64 %t36, i64 %t11)
    %t46 = call i32 @nox_exception_pending(i64 %rt)
    %t47 = icmp ne i32 %t46, 0
    br i1 %t47, label %ctor_init_failed6, label %ctor_init_cont7
ctor_init_failed6:
    %t49 = icmp eq i64 %t36, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %release_skip9, label %release8
release8:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t36)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    br label %ctor_init_cont7
ctor_init_cont7:
    %t51 = sub i64 %rt, 48
    %t53 = inttoptr i64 %t51 to ptr
    %t54 = load i8, ptr %t53, !tbaa !8
    %t52 = zext i8 %t54 to i32
    %t55 = sub i64 %rt, 64
    %t57 = inttoptr i64 %t55 to ptr
    %t56 = load i64, ptr %t57, !tbaa !8
    %t58 = icmp ne i32 %t52, 0
    br i1 %t58, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t60 = icmp ne i64 %t56, 0
    %t59 = zext i1 %t60 to i32
    br label %exc_done13
exc_slow11:
    %t61 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t62 = phi i32 [ %t59, %exc_fast12 ], [ %t61, %exc_slow11 ]
    %t63 = icmp ne i32 %t62, 0
    br i1 %t63, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret i64 0
exc_continue15:
    %t64 = add i64 %t36, 24
    %t65 = inttoptr i64 %t64 to ptr
    store i64 488, ptr %t65
    call void @nox_raise(i64 %rt, i64 %t36, i64 488)
    %t66 = sub i64 %rt, 48
    %t68 = inttoptr i64 %t66 to ptr
    %t69 = load i8, ptr %t68, !tbaa !8
    %t67 = zext i8 %t69 to i32
    %t70 = sub i64 %rt, 64
    %t72 = inttoptr i64 %t70 to ptr
    %t71 = load i64, ptr %t72, !tbaa !8
    %t73 = icmp ne i32 %t67, 0
    br i1 %t73, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t75 = icmp ne i64 %t71, 0
    %t74 = zext i1 %t75 to i32
    br label %exc_done18
exc_slow16:
    %t76 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t77 = phi i32 [ %t74, %exc_fast17 ], [ %t76, %exc_slow16 ]
    %t78 = icmp ne i32 %t77, 0
    br i1 %t78, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret i64 0
exc_continue20:
    br label %if_end0
if_end0:
    %t79 = load i64, ptr %t1
    %t80 = load i64, ptr %t3
    %t81 = call i64 @nox_format_str_raw(i64 %rt, i64 %t79, i64 %t80)
    ret i64 %t81
after_return21:
    br label %fn_end22
fn_end22:
    ret i64 0
}
define i64 @chr(i64 %rt, i64 %p_cp) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store i64 %p_cp, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = call i64 @nox_chr_raw(i64 %rt, i64 %t2)
    ret i64 %t3
after_return0:
    br label %fn_end1
fn_end1:
    ret i64 0
}
define i64 @ord(i64 %rt, i64 %p_s) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    store i64 %p_s, ptr %t1
    %t4 = load i64, ptr %t1
    %t5 = call i64 @nox_ord_raw(i64 %t4)
    store i64 %t5, ptr %t3
    %t6 = load i64, ptr %t3
    %t8 = icmp slt i64 %t6, 0
    %t7 = zext i1 %t8 to i32
    %t9 = icmp ne i32 %t7, 0
    br i1 %t9, label %if_then1, label %if_end0
if_then1:
    %t10 = add i64 ptrtoint (ptr @str89 to i64), 16
    %t14 = sub i64 %rt, 24
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16
    %t18 = icmp eq i64 %t15, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %calloc_slow2, label %calloc_chk3
calloc_chk3:
    %t20 = sub i64 %rt, 32
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t23 = add i64 %t21, 16
    %t25 = inttoptr i64 %t23 to ptr
    %t24 = load i64, ptr %t25
    %t27 = icmp ne i64 %t24, 0
    %t26 = zext i1 %t27 to i32
    %t28 = icmp ne i32 %t26, 0
    br i1 %t28, label %calloc_pop4, label %calloc_slow2
calloc_pop4:
    %t30 = inttoptr i64 %t24 to ptr
    %t29 = load i64, ptr %t30
    %t31 = inttoptr i64 %t23 to ptr
    store i64 %t29, ptr %t31
    %t32 = inttoptr i64 %t24 to ptr
    store i64 1, ptr %t32
    %t33 = add i64 %t24, 8
    store i64 %t33, ptr %t13
    br label %calloc_done5
calloc_slow2:
    %t34 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t34, ptr %t13
    br label %calloc_done5
calloc_done5:
    %t35 = load i64, ptr %t13
    %t36 = inttoptr i64 %t35 to ptr
    store i64 19, ptr %t36
    %t37 = add i64 %t35, 8
    %t38 = inttoptr i64 %t37 to ptr
    store i64 ptrtoint (ptr @ValueError_vtable to i64), ptr %t38
    %t39 = add i64 %t35, 16
    %t40 = inttoptr i64 %t39 to ptr
    store i64 0, ptr %t40
    %t41 = add i64 %t35, 24
    %t42 = inttoptr i64 %t41 to ptr
    store i64 0, ptr %t42
    %t43 = add i64 %t35, 32
    %t44 = inttoptr i64 %t43 to ptr
    store i64 0, ptr %t44
    call void @Exception___init__(i64 %rt, i64 %t35, i64 %t10)
    %t45 = call i32 @nox_exception_pending(i64 %rt)
    %t46 = icmp ne i32 %t45, 0
    br i1 %t46, label %ctor_init_failed6, label %ctor_init_cont7
ctor_init_failed6:
    %t48 = icmp eq i64 %t35, 0
    %t47 = zext i1 %t48 to i32
    %t49 = icmp ne i32 %t47, 0
    br i1 %t49, label %release_skip9, label %release8
release8:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t35)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    br label %ctor_init_cont7
ctor_init_cont7:
    %t50 = sub i64 %rt, 48
    %t52 = inttoptr i64 %t50 to ptr
    %t53 = load i8, ptr %t52, !tbaa !8
    %t51 = zext i8 %t53 to i32
    %t54 = sub i64 %rt, 64
    %t56 = inttoptr i64 %t54 to ptr
    %t55 = load i64, ptr %t56, !tbaa !8
    %t57 = icmp ne i32 %t51, 0
    br i1 %t57, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t59 = icmp ne i64 %t55, 0
    %t58 = zext i1 %t59 to i32
    br label %exc_done13
exc_slow11:
    %t60 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t61 = phi i32 [ %t58, %exc_fast12 ], [ %t60, %exc_slow11 ]
    %t62 = icmp ne i32 %t61, 0
    br i1 %t62, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret i64 0
exc_continue15:
    %t63 = add i64 %t35, 24
    %t64 = inttoptr i64 %t63 to ptr
    store i64 497, ptr %t64
    call void @nox_raise(i64 %rt, i64 %t35, i64 497)
    %t65 = sub i64 %rt, 48
    %t67 = inttoptr i64 %t65 to ptr
    %t68 = load i8, ptr %t67, !tbaa !8
    %t66 = zext i8 %t68 to i32
    %t69 = sub i64 %rt, 64
    %t71 = inttoptr i64 %t69 to ptr
    %t70 = load i64, ptr %t71, !tbaa !8
    %t72 = icmp ne i32 %t66, 0
    br i1 %t72, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t74 = icmp ne i64 %t70, 0
    %t73 = zext i1 %t74 to i32
    br label %exc_done18
exc_slow16:
    %t75 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t76 = phi i32 [ %t73, %exc_fast17 ], [ %t75, %exc_slow16 ]
    %t77 = icmp ne i32 %t76, 0
    br i1 %t77, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret i64 0
exc_continue20:
    br label %if_end0
if_end0:
    %t78 = load i64, ptr %t3
    ret i64 %t78
after_return21:
    br label %fn_end22
fn_end22:
    ret i64 0
}
define i32 @any(i64 %rt, i64 %p_xs) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [4 x i8], align 4
    %t5 = alloca [8 x i8], align 8
    store i64 %p_xs, ptr %t1
    store i64 0, ptr %t5
    %t6 = load i64, ptr %t1
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load i64, ptr %t8
    br label %forlist_cond0
forlist_cond0:
    %t9 = load i64, ptr %t5
    %t11 = icmp slt i64 %t9, %t7
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %forlist_body1, label %forlist_end2
forlist_body1:
    %t13 = add i64 %t9, 0
    %t14 = add i64 %t6, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16, !tbaa !6
    %t17 = add i64 %t15, %t13
    %t19 = inttoptr i64 %t17 to ptr
    %t20 = load i8, ptr %t19, !tbaa !2
    %t18 = zext i8 %t20 to i32
    store i32 %t18, ptr %t3
    %t21 = load i32, ptr %t3
    %t22 = icmp ne i32 %t21, 0
    br i1 %t22, label %if_then5, label %if_end4
if_then5:
    ret i32 1
after_return6:
    br label %if_end4
if_end4:
    br label %forlist_step3
forlist_step3:
    %t23 = load i64, ptr %t5
    %t24 = add i64 %t23, 1
    store i64 %t24, ptr %t5
    br label %forlist_cond0
forlist_end2:
    ret i32 0
after_return7:
    br label %fn_end8
fn_end8:
    ret i32 0
}
define i32 @all(i64 %rt, i64 %p_xs) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [4 x i8], align 4
    %t5 = alloca [8 x i8], align 8
    store i64 %p_xs, ptr %t1
    store i64 0, ptr %t5
    %t6 = load i64, ptr %t1
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load i64, ptr %t8
    br label %forlist_cond0
forlist_cond0:
    %t9 = load i64, ptr %t5
    %t11 = icmp slt i64 %t9, %t7
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %forlist_body1, label %forlist_end2
forlist_body1:
    %t13 = add i64 %t9, 0
    %t14 = add i64 %t6, 16
    %t16 = inttoptr i64 %t14 to ptr
    %t15 = load i64, ptr %t16, !tbaa !6
    %t17 = add i64 %t15, %t13
    %t19 = inttoptr i64 %t17 to ptr
    %t20 = load i8, ptr %t19, !tbaa !2
    %t18 = zext i8 %t20 to i32
    store i32 %t18, ptr %t3
    %t21 = load i32, ptr %t3
    %t22 = xor i32 %t21, 1
    %t23 = icmp ne i32 %t22, 0
    br i1 %t23, label %if_then5, label %if_end4
if_then5:
    ret i32 0
after_return6:
    br label %if_end4
if_end4:
    br label %forlist_step3
forlist_step3:
    %t24 = load i64, ptr %t5
    %t25 = add i64 %t24, 1
    store i64 %t25, ptr %t5
    br label %forlist_cond0
forlist_end2:
    ret i32 1
after_return7:
    br label %fn_end8
fn_end8:
    ret i32 0
}
define i64 @sum(i64 %rt, i64 %p_xs, i64 %p_start) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    store i64 %p_xs, ptr %t1
    store i64 %p_start, ptr %t3
    %t10 = load i64, ptr %t3
    store i64 %t10, ptr %t5
    store i64 0, ptr %t9
    %t11 = load i64, ptr %t1
    %t13 = inttoptr i64 %t11 to ptr
    %t12 = load i64, ptr %t13
    br label %forlist_cond0
forlist_cond0:
    %t14 = load i64, ptr %t9
    %t16 = icmp slt i64 %t14, %t12
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %forlist_body1, label %forlist_end2
forlist_body1:
    %t18 = shl i64 %t14, 3
    %t19 = add i64 %t11, 16
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21, !tbaa !6
    %t22 = add i64 %t20, %t18
    %t24 = inttoptr i64 %t22 to ptr
    %t23 = load i64, ptr %t24, !tbaa !2
    store i64 %t23, ptr %t7
    %t25 = load i64, ptr %t5
    %t26 = load i64, ptr %t7
    %t27 = add i64 %t25, %t26
    store i64 %t27, ptr %t5
    br label %forlist_step3
forlist_step3:
    %t28 = load i64, ptr %t9
    %t29 = add i64 %t28, 1
    store i64 %t29, ptr %t9
    br label %forlist_cond0
forlist_end2:
    %t30 = load i64, ptr %t5
    ret i64 %t30
after_return4:
    br label %fn_end5
fn_end5:
    ret i64 0
}
define double @sum_float(i64 %rt, i64 %p_xs, double %p_start) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    store i64 %p_xs, ptr %t1
    store double %p_start, ptr %t3
    %t10 = load double, ptr %t3
    store double %t10, ptr %t5
    store i64 0, ptr %t9
    %t11 = load i64, ptr %t1
    %t13 = inttoptr i64 %t11 to ptr
    %t12 = load i64, ptr %t13
    br label %forlist_cond0
forlist_cond0:
    %t14 = load i64, ptr %t9
    %t16 = icmp slt i64 %t14, %t12
    %t15 = zext i1 %t16 to i32
    %t17 = icmp ne i32 %t15, 0
    br i1 %t17, label %forlist_body1, label %forlist_end2
forlist_body1:
    %t18 = shl i64 %t14, 3
    %t19 = add i64 %t11, 16
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21, !tbaa !6
    %t22 = add i64 %t20, %t18
    %t24 = inttoptr i64 %t22 to ptr
    %t23 = load double, ptr %t24, !tbaa !2
    store double %t23, ptr %t7
    %t25 = load double, ptr %t5
    %t26 = load double, ptr %t7
    %t27 = fadd double %t25, %t26
    store double %t27, ptr %t5
    br label %forlist_step3
forlist_step3:
    %t28 = load i64, ptr %t9
    %t29 = add i64 %t28, 1
    store i64 %t29, ptr %t9
    br label %forlist_cond0
forlist_end2:
    %t30 = load double, ptr %t5
    ret double %t30
after_return4:
    br label %fn_end5
fn_end5:
    ret double 0.0
}
define i64 @nox_os_arg_count(i64 %rt) nounwind {
start:
    %t0 = call i64 @nox_os_arg_count_raw()
    ret i64 %t0
after_return0:
    br label %fn_end1
fn_end1:
    ret i64 0
}
define i64 @nox_os_arg(i64 %rt, i64 %p_i) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store i64 %p_i, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = call i64 @nox_os_arg_raw(i64 %rt, i64 %t2)
    ret i64 %t3
after_return0:
    br label %fn_end1
fn_end1:
    ret i64 0
}
define i64 @nox_os_getenv(i64 %rt, i64 %p_name) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t12 = alloca [8 x i8], align 8
    store i64 %p_name, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = call i64 @nox_os_has_env(i64 %t2)
    %t5 = icmp eq i64 %t3, 0
    %t4 = zext i1 %t5 to i32
    %t6 = icmp ne i32 %t4, 0
    br i1 %t6, label %if_then1, label %if_end0
if_then1:
    %t7 = add i64 ptrtoint (ptr @str90 to i64), 16
    %t8 = load i64, ptr %t1
    %t9 = call i64 @nox_str_concat(i64 %rt, i64 %t7, i64 %t8)
    %t13 = sub i64 %rt, 24
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load i64, ptr %t15
    %t17 = icmp eq i64 %t14, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %calloc_slow2, label %calloc_chk3
calloc_chk3:
    %t19 = sub i64 %rt, 32
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load i64, ptr %t21
    %t22 = add i64 %t20, 16
    %t24 = inttoptr i64 %t22 to ptr
    %t23 = load i64, ptr %t24
    %t26 = icmp ne i64 %t23, 0
    %t25 = zext i1 %t26 to i32
    %t27 = icmp ne i32 %t25, 0
    br i1 %t27, label %calloc_pop4, label %calloc_slow2
calloc_pop4:
    %t29 = inttoptr i64 %t23 to ptr
    %t28 = load i64, ptr %t29
    %t30 = inttoptr i64 %t22 to ptr
    store i64 %t28, ptr %t30
    %t31 = inttoptr i64 %t23 to ptr
    store i64 1, ptr %t31
    %t32 = add i64 %t23, 8
    store i64 %t32, ptr %t12
    br label %calloc_done5
calloc_slow2:
    %t33 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t33, ptr %t12
    br label %calloc_done5
calloc_done5:
    %t34 = load i64, ptr %t12
    %t35 = inttoptr i64 %t34 to ptr
    store i64 9, ptr %t35
    %t36 = add i64 %t34, 8
    %t37 = inttoptr i64 %t36 to ptr
    store i64 ptrtoint (ptr @nox_os_OsError_vtable to i64), ptr %t37
    %t38 = add i64 %t34, 16
    %t39 = inttoptr i64 %t38 to ptr
    store i64 0, ptr %t39
    %t40 = add i64 %t34, 24
    %t41 = inttoptr i64 %t40 to ptr
    store i64 0, ptr %t41
    %t42 = add i64 %t34, 32
    %t43 = inttoptr i64 %t42 to ptr
    store i64 0, ptr %t43
    call void @Exception___init___c(i64 %rt, i64 %t34, i64 %t9)
    %t44 = call i32 @nox_exception_pending(i64 %rt)
    %t45 = icmp ne i32 %t44, 0
    br i1 %t45, label %ctor_init_failed6, label %ctor_init_cont7
ctor_init_failed6:
    %t47 = icmp eq i64 %t34, 0
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %release_skip9, label %release8
release8:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t34)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    br label %ctor_init_cont7
ctor_init_cont7:
    %t49 = sub i64 %rt, 48
    %t51 = inttoptr i64 %t49 to ptr
    %t52 = load i8, ptr %t51, !tbaa !8
    %t50 = zext i8 %t52 to i32
    %t53 = sub i64 %rt, 64
    %t55 = inttoptr i64 %t53 to ptr
    %t54 = load i64, ptr %t55, !tbaa !8
    %t56 = icmp ne i32 %t50, 0
    br i1 %t56, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t58 = icmp ne i64 %t54, 0
    %t57 = zext i1 %t58 to i32
    br label %exc_done13
exc_slow11:
    %t59 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t60 = phi i32 [ %t57, %exc_fast12 ], [ %t59, %exc_slow11 ]
    %t61 = icmp ne i32 %t60, 0
    br i1 %t61, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret i64 0
exc_continue15:
    %t62 = add i64 %t34, 24
    %t63 = inttoptr i64 %t62 to ptr
    store i64 37, ptr %t63
    call void @nox_raise(i64 %rt, i64 %t34, i64 37)
    %t64 = sub i64 %rt, 48
    %t66 = inttoptr i64 %t64 to ptr
    %t67 = load i8, ptr %t66, !tbaa !8
    %t65 = zext i8 %t67 to i32
    %t68 = sub i64 %rt, 64
    %t70 = inttoptr i64 %t68 to ptr
    %t69 = load i64, ptr %t70, !tbaa !8
    %t71 = icmp ne i32 %t65, 0
    br i1 %t71, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t73 = icmp ne i64 %t69, 0
    %t72 = zext i1 %t73 to i32
    br label %exc_done18
exc_slow16:
    %t74 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t75 = phi i32 [ %t72, %exc_fast17 ], [ %t74, %exc_slow16 ]
    %t76 = icmp ne i32 %t75, 0
    br i1 %t76, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret i64 0
exc_continue20:
    br label %if_end0
if_end0:
    %t77 = load i64, ptr %t1
    %t78 = call i64 @nox_os_getenv_raw(i64 %rt, i64 %t77)
    ret i64 %t78
after_return21:
    br label %fn_end22
fn_end22:
    ret i64 0
}
define void @nox_os_exit(i64 %rt, i64 %p_code) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    store i64 %p_code, ptr %t1
    %t2 = load i64, ptr %t1
    call void @nox_os_exit_raw(i64 %t2)
    br label %fn_end0
fn_end0:
    ret void
}
define void @nox_os_set_var(i64 %rt, i64 %p_name, i64 %p_value) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_name, ptr %t1
    store i64 %p_value, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = load i64, ptr %t3
    call void @nox_os_set_var_raw(i64 %t4, i64 %t5)
    br label %fn_end0
fn_end0:
    ret void
}
define i64 @nox_os_current_dir(i64 %rt) nounwind {
start:
    %t0 = call i64 @nox_os_current_dir_raw(i64 %rt)
    ret i64 %t0
after_return0:
    br label %fn_end1
fn_end1:
    ret i64 0
}
define i64 @nox_os_environ(i64 %rt) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t48 = alloca [8 x i8], align 8
    store i64 0, ptr %t1
    store i64 0, ptr %t3
    %t10 = call i64 @nox_dict_new(i64 %rt, i32 1)
    %t11 = load i64, ptr %t1
    %t13 = icmp eq i64 %t11, 0
    %t12 = zext i1 %t13 to i32
    %t14 = icmp ne i32 %t12, 0
    br i1 %t14, label %release_skip1, label %release0
release0:
    call void @nox_dict_release(i64 %rt, i64 %t11, i32 1, i32 1, i32 0)
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    store i64 0, ptr %t1
    store i64 %t10, ptr %t1
    %t15 = call i64 @nox_os_environ_raw(i64 %rt)
    %t16 = load i64, ptr %t3
    %t18 = icmp eq i64 %t16, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %release_skip4, label %release3
release3:
    call void @List_str_release(i64 %rt, i64 %t16)
    br label %release_done5
release_skip4:
    br label %release_done5
release_done5:
    store i64 0, ptr %t3
    store i64 %t15, ptr %t3
    store i64 0, ptr %t7
    %t20 = load i64, ptr %t3
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    br label %forlist_cond6
forlist_cond6:
    %t23 = load i64, ptr %t7
    %t25 = icmp slt i64 %t23, %t21
    %t24 = zext i1 %t25 to i32
    %t26 = icmp ne i32 %t24, 0
    br i1 %t26, label %forlist_body7, label %forlist_end8
forlist_body7:
    %t27 = shl i64 %t23, 3
    %t28 = add i64 %t20, 16
    %t30 = inttoptr i64 %t28 to ptr
    %t29 = load i64, ptr %t30, !tbaa !6
    %t31 = add i64 %t29, %t27
    %t33 = inttoptr i64 %t31 to ptr
    %t32 = load i64, ptr %t33, !tbaa !2
    store i64 %t32, ptr %t5
    %t34 = load i64, ptr %t5
    %t35 = add i64 ptrtoint (ptr @str91 to i64), 16
    %t36 = call i64 @nox_str_find(i64 %t34, i64 %t35)
    store i64 %t36, ptr %t9
    %t37 = load i64, ptr %t9
    %t39 = icmp sgt i64 %t37, 0
    %t38 = zext i1 %t39 to i32
    %t40 = icmp ne i32 %t38, 0
    br i1 %t40, label %if_then11, label %if_end10
if_then11:
    %t41 = load i64, ptr %t1
    %t42 = load i64, ptr %t5
    %t43 = load i64, ptr %t9
    %t44 = add i64 %t43, 1
    %t45 = load i64, ptr %t5
    %t50 = icmp eq i64 %t45, 0
    %t49 = zext i1 %t50 to i32
    %t51 = icmp ne i32 %t49, 0
    br i1 %t51, label %strlen_slow14, label %strlen_chk12
strlen_chk12:
    %t52 = sub i64 %t45, 8
    %t54 = inttoptr i64 %t52 to ptr
    %t53 = load i64, ptr %t54
    %t55 = lshr i64 %t53, 61
    %t56 = and i64 %t55, 3
    %t58 = icmp eq i64 %t56, 1
    %t57 = zext i1 %t58 to i32
    %t59 = icmp ne i32 %t57, 0
    br i1 %t59, label %strlen_fast13, label %strlen_slow14
strlen_fast13:
    %t60 = and i64 %t53, 4503599627370495
    store i64 %t60, ptr %t48
    br label %strlen_done15
strlen_slow14:
    %t61 = call i64 @nox_str_char_count(i64 %t45)
    store i64 %t61, ptr %t48
    br label %strlen_done15
strlen_done15:
    %t62 = load i64, ptr %t48
    %t63 = call i64 @nox_str_slice_op(i64 %rt, i64 %t42, i64 %t44, i32 1, i64 %t62, i32 1, i64 0, i32 0)
    %t64 = load i64, ptr %t5
    %t65 = load i64, ptr %t9
    %t66 = call i64 @nox_str_slice_op(i64 %rt, i64 %t64, i64 0, i32 1, i64 %t65, i32 1, i64 0, i32 0)
    call void @nox_dict_set(i64 %rt, i64 %t41, i32 1, i32 1, i32 0, i64 %t66, i64 %t63)
    br label %if_end10
if_end10:
    br label %forlist_step9
forlist_step9:
    %t67 = load i64, ptr %t7
    %t68 = add i64 %t67, 1
    store i64 %t68, ptr %t7
    br label %forlist_cond6
forlist_end8:
    %t69 = load i64, ptr %t1
    %t70 = load i64, ptr %t3
    %t72 = icmp eq i64 %t70, 0
    %t71 = zext i1 %t72 to i32
    %t73 = icmp ne i32 %t71, 0
    br i1 %t73, label %release_skip17, label %release16
release16:
    call void @List_str_release(i64 %rt, i64 %t70)
    br label %release_done18
release_skip17:
    br label %release_done18
release_done18:
    store i64 0, ptr %t3
    ret i64 %t69
after_return19:
    %t74 = load i64, ptr %t1
    %t76 = icmp eq i64 %t74, 0
    %t75 = zext i1 %t76 to i32
    %t77 = icmp ne i32 %t75, 0
    br i1 %t77, label %release_skip21, label %release20
release20:
    call void @nox_dict_release(i64 %rt, i64 %t74, i32 1, i32 1, i32 0)
    br label %release_done22
release_skip21:
    br label %release_done22
release_done22:
    store i64 0, ptr %t1
    %t78 = load i64, ptr %t3
    %t80 = icmp eq i64 %t78, 0
    %t79 = zext i1 %t80 to i32
    %t81 = icmp ne i32 %t79, 0
    br i1 %t81, label %release_skip24, label %release23
release23:
    call void @List_str_release(i64 %rt, i64 %t78)
    br label %release_done25
release_skip24:
    br label %release_done25
release_done25:
    store i64 0, ptr %t3
    br label %fn_end26
fn_end26:
    ret i64 0
}
define void @nox_os_write_stdout(i64 %rt, i64 %p_s) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t10 = alloca [8 x i8], align 8
    store i64 %p_s, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = call i64 @nox_os_write_fd_raw(i64 1, i64 %t2)
    %t5 = icmp ne i64 %t3, 0
    %t4 = zext i1 %t5 to i32
    %t6 = icmp ne i32 %t4, 0
    br i1 %t6, label %if_then1, label %if_end0
if_then1:
    %t7 = add i64 ptrtoint (ptr @str92 to i64), 16
    %t11 = sub i64 %rt, 24
    %t13 = inttoptr i64 %t11 to ptr
    %t12 = load i64, ptr %t13
    %t15 = icmp eq i64 %t12, 0
    %t14 = zext i1 %t15 to i32
    %t16 = icmp ne i32 %t14, 0
    br i1 %t16, label %calloc_slow2, label %calloc_chk3
calloc_chk3:
    %t17 = sub i64 %rt, 32
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19
    %t20 = add i64 %t18, 16
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t24 = icmp ne i64 %t21, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %calloc_pop4, label %calloc_slow2
calloc_pop4:
    %t27 = inttoptr i64 %t21 to ptr
    %t26 = load i64, ptr %t27
    %t28 = inttoptr i64 %t20 to ptr
    store i64 %t26, ptr %t28
    %t29 = inttoptr i64 %t21 to ptr
    store i64 1, ptr %t29
    %t30 = add i64 %t21, 8
    store i64 %t30, ptr %t10
    br label %calloc_done5
calloc_slow2:
    %t31 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t31, ptr %t10
    br label %calloc_done5
calloc_done5:
    %t32 = load i64, ptr %t10
    %t33 = inttoptr i64 %t32 to ptr
    store i64 9, ptr %t33
    %t34 = add i64 %t32, 8
    %t35 = inttoptr i64 %t34 to ptr
    store i64 ptrtoint (ptr @nox_os_OsError_vtable to i64), ptr %t35
    %t36 = add i64 %t32, 16
    %t37 = inttoptr i64 %t36 to ptr
    store i64 0, ptr %t37
    %t38 = add i64 %t32, 24
    %t39 = inttoptr i64 %t38 to ptr
    store i64 0, ptr %t39
    %t40 = add i64 %t32, 32
    %t41 = inttoptr i64 %t40 to ptr
    store i64 0, ptr %t41
    call void @Exception___init__(i64 %rt, i64 %t32, i64 %t7)
    %t42 = call i32 @nox_exception_pending(i64 %rt)
    %t43 = icmp ne i32 %t42, 0
    br i1 %t43, label %ctor_init_failed6, label %ctor_init_cont7
ctor_init_failed6:
    %t45 = icmp eq i64 %t32, 0
    %t44 = zext i1 %t45 to i32
    %t46 = icmp ne i32 %t44, 0
    br i1 %t46, label %release_skip9, label %release8
release8:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t32)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    br label %ctor_init_cont7
ctor_init_cont7:
    %t47 = sub i64 %rt, 48
    %t49 = inttoptr i64 %t47 to ptr
    %t50 = load i8, ptr %t49, !tbaa !8
    %t48 = zext i8 %t50 to i32
    %t51 = sub i64 %rt, 64
    %t53 = inttoptr i64 %t51 to ptr
    %t52 = load i64, ptr %t53, !tbaa !8
    %t54 = icmp ne i32 %t48, 0
    br i1 %t54, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t56 = icmp ne i64 %t52, 0
    %t55 = zext i1 %t56 to i32
    br label %exc_done13
exc_slow11:
    %t57 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t58 = phi i32 [ %t55, %exc_fast12 ], [ %t57, %exc_slow11 ]
    %t59 = icmp ne i32 %t58, 0
    br i1 %t59, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret void
exc_continue15:
    %t60 = add i64 %t32, 24
    %t61 = inttoptr i64 %t60 to ptr
    store i64 63, ptr %t61
    call void @nox_raise(i64 %rt, i64 %t32, i64 63)
    %t62 = sub i64 %rt, 48
    %t64 = inttoptr i64 %t62 to ptr
    %t65 = load i8, ptr %t64, !tbaa !8
    %t63 = zext i8 %t65 to i32
    %t66 = sub i64 %rt, 64
    %t68 = inttoptr i64 %t66 to ptr
    %t67 = load i64, ptr %t68, !tbaa !8
    %t69 = icmp ne i32 %t63, 0
    br i1 %t69, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t71 = icmp ne i64 %t67, 0
    %t70 = zext i1 %t71 to i32
    br label %exc_done18
exc_slow16:
    %t72 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t73 = phi i32 [ %t70, %exc_fast17 ], [ %t72, %exc_slow16 ]
    %t74 = icmp ne i32 %t73, 0
    br i1 %t74, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret void
exc_continue20:
    br label %if_end0
if_end0:
    br label %fn_end21
fn_end21:
    ret void
}
define void @nox_os_write_stderr(i64 %rt, i64 %p_s) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t10 = alloca [8 x i8], align 8
    store i64 %p_s, ptr %t1
    %t2 = load i64, ptr %t1
    %t3 = call i64 @nox_os_write_fd_raw(i64 2, i64 %t2)
    %t5 = icmp ne i64 %t3, 0
    %t4 = zext i1 %t5 to i32
    %t6 = icmp ne i32 %t4, 0
    br i1 %t6, label %if_then1, label %if_end0
if_then1:
    %t7 = add i64 ptrtoint (ptr @str93 to i64), 16
    %t11 = sub i64 %rt, 24
    %t13 = inttoptr i64 %t11 to ptr
    %t12 = load i64, ptr %t13
    %t15 = icmp eq i64 %t12, 0
    %t14 = zext i1 %t15 to i32
    %t16 = icmp ne i32 %t14, 0
    br i1 %t16, label %calloc_slow2, label %calloc_chk3
calloc_chk3:
    %t17 = sub i64 %rt, 32
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19
    %t20 = add i64 %t18, 16
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t24 = icmp ne i64 %t21, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %calloc_pop4, label %calloc_slow2
calloc_pop4:
    %t27 = inttoptr i64 %t21 to ptr
    %t26 = load i64, ptr %t27
    %t28 = inttoptr i64 %t20 to ptr
    store i64 %t26, ptr %t28
    %t29 = inttoptr i64 %t21 to ptr
    store i64 1, ptr %t29
    %t30 = add i64 %t21, 8
    store i64 %t30, ptr %t10
    br label %calloc_done5
calloc_slow2:
    %t31 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t31, ptr %t10
    br label %calloc_done5
calloc_done5:
    %t32 = load i64, ptr %t10
    %t33 = inttoptr i64 %t32 to ptr
    store i64 9, ptr %t33
    %t34 = add i64 %t32, 8
    %t35 = inttoptr i64 %t34 to ptr
    store i64 ptrtoint (ptr @nox_os_OsError_vtable to i64), ptr %t35
    %t36 = add i64 %t32, 16
    %t37 = inttoptr i64 %t36 to ptr
    store i64 0, ptr %t37
    %t38 = add i64 %t32, 24
    %t39 = inttoptr i64 %t38 to ptr
    store i64 0, ptr %t39
    %t40 = add i64 %t32, 32
    %t41 = inttoptr i64 %t40 to ptr
    store i64 0, ptr %t41
    call void @Exception___init__(i64 %rt, i64 %t32, i64 %t7)
    %t42 = call i32 @nox_exception_pending(i64 %rt)
    %t43 = icmp ne i32 %t42, 0
    br i1 %t43, label %ctor_init_failed6, label %ctor_init_cont7
ctor_init_failed6:
    %t45 = icmp eq i64 %t32, 0
    %t44 = zext i1 %t45 to i32
    %t46 = icmp ne i32 %t44, 0
    br i1 %t46, label %release_skip9, label %release8
release8:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t32)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    br label %ctor_init_cont7
ctor_init_cont7:
    %t47 = sub i64 %rt, 48
    %t49 = inttoptr i64 %t47 to ptr
    %t50 = load i8, ptr %t49, !tbaa !8
    %t48 = zext i8 %t50 to i32
    %t51 = sub i64 %rt, 64
    %t53 = inttoptr i64 %t51 to ptr
    %t52 = load i64, ptr %t53, !tbaa !8
    %t54 = icmp ne i32 %t48, 0
    br i1 %t54, label %exc_slow11, label %exc_fast12
exc_fast12:
    %t56 = icmp ne i64 %t52, 0
    %t55 = zext i1 %t56 to i32
    br label %exc_done13
exc_slow11:
    %t57 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done13
exc_done13:
    %t58 = phi i32 [ %t55, %exc_fast12 ], [ %t57, %exc_slow11 ]
    %t59 = icmp ne i32 %t58, 0
    br i1 %t59, label %exc_propagate14, label %exc_continue15
exc_propagate14:
    ret void
exc_continue15:
    %t60 = add i64 %t32, 24
    %t61 = inttoptr i64 %t60 to ptr
    store i64 67, ptr %t61
    call void @nox_raise(i64 %rt, i64 %t32, i64 67)
    %t62 = sub i64 %rt, 48
    %t64 = inttoptr i64 %t62 to ptr
    %t65 = load i8, ptr %t64, !tbaa !8
    %t63 = zext i8 %t65 to i32
    %t66 = sub i64 %rt, 64
    %t68 = inttoptr i64 %t66 to ptr
    %t67 = load i64, ptr %t68, !tbaa !8
    %t69 = icmp ne i32 %t63, 0
    br i1 %t69, label %exc_slow16, label %exc_fast17
exc_fast17:
    %t71 = icmp ne i64 %t67, 0
    %t70 = zext i1 %t71 to i32
    br label %exc_done18
exc_slow16:
    %t72 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done18
exc_done18:
    %t73 = phi i32 [ %t70, %exc_fast17 ], [ %t72, %exc_slow16 ]
    %t74 = icmp ne i32 %t73, 0
    br i1 %t74, label %exc_propagate19, label %exc_continue20
exc_propagate19:
    ret void
exc_continue20:
    br label %if_end0
if_end0:
    br label %fn_end21
fn_end21:
    ret void
}
define i64 @nox_os_executable_path(i64 %rt) nounwind {
start:
    %t0 = call i64 @nox_os_executable_path_raw(i64 %rt)
    ret i64 %t0
after_return0:
    br label %fn_end1
fn_end1:
    ret i64 0
}
define i64 @nox_os_env_names(i64 %rt) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    store i64 0, ptr %t1
    store i64 0, ptr %t3
    %t8 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    %t9 = inttoptr i64 %t8 to ptr
    store i64 0, ptr %t9
    %t10 = add i64 %t8, 8
    %t11 = inttoptr i64 %t10 to ptr
    store i64 0, ptr %t11
    %t12 = add i64 %t8, 24
    %t13 = add i64 %t8, 16
    %t14 = inttoptr i64 %t13 to ptr
    store i64 %t12, ptr %t14
    %t15 = load i64, ptr %t1
    %t17 = icmp eq i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %release_skip1, label %release0
release0:
    call void @List_str_release(i64 %rt, i64 %t15)
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    store i64 0, ptr %t1
    store i64 %t8, ptr %t1
    %t19 = call i64 @nox_os_environ(i64 %rt)
    %t20 = sub i64 %rt, 48
    %t22 = inttoptr i64 %t20 to ptr
    %t23 = load i8, ptr %t22, !tbaa !8
    %t21 = zext i8 %t23 to i32
    %t24 = sub i64 %rt, 64
    %t26 = inttoptr i64 %t24 to ptr
    %t25 = load i64, ptr %t26, !tbaa !8
    %t27 = icmp ne i32 %t21, 0
    br i1 %t27, label %exc_slow3, label %exc_fast4
exc_fast4:
    %t29 = icmp ne i64 %t25, 0
    %t28 = zext i1 %t29 to i32
    br label %exc_done5
exc_slow3:
    %t30 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done5
exc_done5:
    %t31 = phi i32 [ %t28, %exc_fast4 ], [ %t30, %exc_slow3 ]
    %t32 = icmp ne i32 %t31, 0
    br i1 %t32, label %exc_propagate6, label %exc_continue7
exc_propagate6:
    %t33 = load i64, ptr %t1
    %t35 = icmp eq i64 %t33, 0
    %t34 = zext i1 %t35 to i32
    %t36 = icmp ne i32 %t34, 0
    br i1 %t36, label %release_skip9, label %release8
release8:
    call void @List_str_release(i64 %rt, i64 %t33)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    store i64 0, ptr %t1
    %t37 = load i64, ptr %t3
    %t39 = icmp eq i64 %t37, 0
    %t38 = zext i1 %t39 to i32
    %t40 = icmp ne i32 %t38, 0
    br i1 %t40, label %release_skip12, label %release11
release11:
    call void @List_str_release(i64 %rt, i64 %t37)
    br label %release_done13
release_skip12:
    br label %release_done13
release_done13:
    store i64 0, ptr %t3
    ret i64 0
exc_continue7:
    %t41 = call i64 @nox_dict_keys(i64 %rt, i64 %t19, i32 1, i64 8)
    %t43 = icmp eq i64 %t19, 0
    %t42 = zext i1 %t43 to i32
    %t44 = icmp ne i32 %t42, 0
    br i1 %t44, label %release_skip15, label %release14
release14:
    call void @nox_dict_release(i64 %rt, i64 %t19, i32 1, i32 1, i32 0)
    br label %release_done16
release_skip15:
    br label %release_done16
release_done16:
    %t45 = load i64, ptr %t3
    %t47 = icmp eq i64 %t45, 0
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %release_skip18, label %release17
release17:
    call void @List_str_release(i64 %rt, i64 %t45)
    br label %release_done19
release_skip18:
    br label %release_done19
release_done19:
    store i64 0, ptr %t3
    store i64 %t41, ptr %t3
    store i64 0, ptr %t7
    %t49 = load i64, ptr %t3
    %t51 = inttoptr i64 %t49 to ptr
    %t50 = load i64, ptr %t51
    br label %forlist_cond20
forlist_cond20:
    %t52 = load i64, ptr %t7
    %t54 = icmp slt i64 %t52, %t50
    %t53 = zext i1 %t54 to i32
    %t55 = icmp ne i32 %t53, 0
    br i1 %t55, label %forlist_body21, label %forlist_end22
forlist_body21:
    %t56 = shl i64 %t52, 3
    %t57 = add i64 %t49, 16
    %t59 = inttoptr i64 %t57 to ptr
    %t58 = load i64, ptr %t59, !tbaa !6
    %t60 = add i64 %t58, %t56
    %t62 = inttoptr i64 %t60 to ptr
    %t61 = load i64, ptr %t62, !tbaa !2
    store i64 %t61, ptr %t5
    %t63 = load i64, ptr %t1
    %t64 = load i64, ptr %t5
    %t66 = icmp eq i64 %t64, 0
    %t65 = zext i1 %t66 to i32
    %t67 = icmp ne i32 %t65, 0
    br i1 %t67, label %retain_skip25, label %retain24
retain24:
    %t68 = sub i64 %t64, 16
    %t70 = inttoptr i64 %t68 to ptr
    %t69 = load atomic i64, ptr %t70 monotonic, align 8
    %t72 = icmp sge i64 %t69, 536870912
    %t71 = zext i1 %t72 to i32
    %t73 = icmp ne i32 %t71, 0
    br i1 %t73, label %retain_done26, label %retain_bump27
retain_bump27:
    %t74 = inttoptr i64 %t68 to ptr
    %t75 = load i64, ptr %t74, align 8
    %t76 = add i64 %t75, 1
    store i64 %t76, ptr %t74, align 8
    br label %retain_done26
retain_skip25:
    br label %retain_done26
retain_done26:
    %t78 = inttoptr i64 %t63 to ptr
    %t77 = load i64, ptr %t78, !tbaa !1
    %t79 = add i64 %t63, 8
    %t81 = inttoptr i64 %t79 to ptr
    %t80 = load i64, ptr %t81, !tbaa !1
    %t83 = icmp sge i64 %t77, %t80
    %t82 = zext i1 %t83 to i32
    %t84 = icmp ne i32 %t82, 0
    br i1 %t84, label %append_grow28, label %append_write29, !prof !0
append_write29:
    %t89 = mul i64 %t77, 8
    %t90 = add i64 %t63, 16
    %t92 = inttoptr i64 %t90 to ptr
    %t91 = load i64, ptr %t92, !tbaa !6
    %t93 = add i64 %t91, %t89
    %t94 = inttoptr i64 %t93 to ptr
    store i64 %t64, ptr %t94, !tbaa !2
    %t95 = add i64 %t77, 1
    %t96 = inttoptr i64 %t63 to ptr
    store i64 %t95, ptr %t96, !tbaa !1
    br label %forlist_step23
forlist_step23:
    %t97 = load i64, ptr %t7
    %t98 = add i64 %t97, 1
    store i64 %t98, ptr %t7
    br label %forlist_cond20
forlist_end22:
    %t99 = load i64, ptr %t1
    %t100 = load i64, ptr %t3
    %t102 = icmp eq i64 %t100, 0
    %t101 = zext i1 %t102 to i32
    %t103 = icmp ne i32 %t101, 0
    br i1 %t103, label %release_skip32, label %release31
release31:
    call void @List_str_release(i64 %rt, i64 %t100)
    br label %release_done33
release_skip32:
    br label %release_done33
release_done33:
    store i64 0, ptr %t3
    ret i64 %t99
after_return34:
    %t104 = load i64, ptr %t1
    %t106 = icmp eq i64 %t104, 0
    %t105 = zext i1 %t106 to i32
    %t107 = icmp ne i32 %t105, 0
    br i1 %t107, label %release_skip36, label %release35
release35:
    call void @List_str_release(i64 %rt, i64 %t104)
    br label %release_done37
release_skip36:
    br label %release_done37
release_done37:
    store i64 0, ptr %t1
    %t108 = load i64, ptr %t3
    %t110 = icmp eq i64 %t108, 0
    %t109 = zext i1 %t110 to i32
    %t111 = icmp ne i32 %t109, 0
    br i1 %t111, label %release_skip39, label %release38
release38:
    call void @List_str_release(i64 %rt, i64 %t108)
    br label %release_done40
release_skip39:
    br label %release_done40
release_done40:
    store i64 0, ptr %t3
    br label %fn_end41
fn_end41:
    ret i64 0
append_grow28:
    %t85 = call i64 @nox_list_grow(i64 %rt, i64 %t63, i64 8)
    %t87 = icmp eq i64 %t85, 0
    %t86 = zext i1 %t87 to i32
    %t88 = icmp ne i32 %t86, 0
    br i1 %t88, label %append_oom30, label %append_write29
append_oom30:
    call void @nox_out_of_memory()
    ret i64 0
}
define i64 @nox_build__esc(i64 %rt, i64 %p_s) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    %t109 = alloca [8 x i8], align 8
    %t172 = alloca [8 x i8], align 8
    %t235 = alloca [8 x i8], align 8
    store i64 0, ptr %t3
    store i64 0, ptr %t5
    store i64 0, ptr %t11
    store i64 %p_s, ptr %t1
    %t14 = add i64 ptrtoint (ptr @str94 to i64), 16
    %t15 = load i64, ptr %t3
    %t17 = icmp eq i64 %t15, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %release_skip1, label %release0
release0:
    %t19 = sub i64 %t15, 16
    %t21 = inttoptr i64 %t19 to ptr
    %t20 = load atomic i64, ptr %t21 monotonic, align 8
    %t23 = icmp sge i64 %t20, 536870912
    %t22 = zext i1 %t23 to i32
    %t24 = icmp ne i32 %t22, 0
    br i1 %t24, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t25 = sub i64 %t15, 16
    %t26 = inttoptr i64 %t25 to ptr
    %t27 = load i64, ptr %t26, align 8
    %t28 = sub i64 %t27, 1
    store i64 %t28, ptr %t26, align 8
    %t30 = icmp sle i64 %t28, 0
    %t29 = zext i1 %t30 to i32
    %t31 = icmp ne i32 %t29, 0
    br i1 %t31, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t15)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    store i64 0, ptr %t3
    store i64 %t14, ptr %t3
    %t32 = load i64, ptr %t1
    %t34 = icmp eq i64 %t32, 0
    %t33 = zext i1 %t34 to i32
    %t35 = icmp ne i32 %t33, 0
    br i1 %t35, label %retain_skip8, label %retain7
retain7:
    %t36 = sub i64 %t32, 16
    %t38 = inttoptr i64 %t36 to ptr
    %t37 = load atomic i64, ptr %t38 monotonic, align 8
    %t40 = icmp sge i64 %t37, 536870912
    %t39 = zext i1 %t40 to i32
    %t41 = icmp ne i32 %t39, 0
    br i1 %t41, label %retain_done9, label %retain_bump10
retain_bump10:
    %t42 = inttoptr i64 %t36 to ptr
    %t43 = load i64, ptr %t42, align 8
    %t44 = add i64 %t43, 1
    store i64 %t44, ptr %t42, align 8
    br label %retain_done9
retain_skip8:
    br label %retain_done9
retain_done9:
    %t45 = load i64, ptr %t11
    %t47 = icmp eq i64 %t45, 0
    %t46 = zext i1 %t47 to i32
    %t48 = icmp ne i32 %t46, 0
    br i1 %t48, label %release_skip12, label %release11
release11:
    %t49 = sub i64 %t45, 16
    %t51 = inttoptr i64 %t49 to ptr
    %t50 = load atomic i64, ptr %t51 monotonic, align 8
    %t53 = icmp sge i64 %t50, 536870912
    %t52 = zext i1 %t53 to i32
    %t54 = icmp ne i32 %t52, 0
    br i1 %t54, label %str_free_done16, label %str_rel_atomic17
str_rel_atomic17:
    %t55 = sub i64 %t45, 16
    %t56 = inttoptr i64 %t55 to ptr
    %t57 = load i64, ptr %t56, align 8
    %t58 = sub i64 %t57, 1
    store i64 %t58, ptr %t56, align 8
    %t60 = icmp sle i64 %t58, 0
    %t59 = zext i1 %t60 to i32
    %t61 = icmp ne i32 %t59, 0
    br i1 %t61, label %str_free14, label %str_free_skip15
str_free14:
    call void @nox_str_free_now(i64 %rt, i64 %t45)
    br label %str_free_done16
str_free_skip15:
    br label %str_free_done16
str_free_done16:
    br label %release_done13
release_skip12:
    br label %release_done13
release_done13:
    store i64 0, ptr %t11
    store i64 %t32, ptr %t11
    %t62 = load i64, ptr %t5
    %t64 = icmp eq i64 %t62, 0
    %t63 = zext i1 %t64 to i32
    %t65 = icmp ne i32 %t63, 0
    br i1 %t65, label %release_skip19, label %release18
release18:
    call void @List_str_release(i64 %rt, i64 %t62)
    br label %release_done20
release_skip19:
    br label %release_done20
release_done20:
    store i64 0, ptr %t5
    %t67 = icmp eq i64 %t32, 0
    %t66 = zext i1 %t67 to i32
    %t68 = icmp ne i32 %t66, 0
    br i1 %t68, label %forstr_list23, label %forstr_chk21
forstr_chk21:
    %t69 = call i64 @nox_str_is_ascii(i64 %t32)
    %t71 = icmp ne i64 %t69, 0
    %t70 = zext i1 %t71 to i32
    %t72 = icmp ne i32 %t70, 0
    br i1 %t72, label %forstr_ascii22, label %forstr_list23
forstr_ascii22:
    %t73 = sub i64 %t32, 8
    %t75 = inttoptr i64 %t73 to ptr
    %t74 = load i64, ptr %t75
    %t76 = and i64 %t74, 4503599627370495
    store i64 %t76, ptr %t13
    br label %forstr_done24
forstr_list23:
    %t77 = call i64 @nox_str_chars(i64 %rt, i64 %t32)
    store i64 %t77, ptr %t5
    %t79 = inttoptr i64 %t77 to ptr
    %t78 = load i64, ptr %t79
    store i64 %t78, ptr %t13
    br label %forstr_done24
forstr_done24:
    store i64 0, ptr %t9
    %t80 = load i64, ptr %t5
    %t81 = load i64, ptr %t13
    %t82 = load i64, ptr %t11
    br label %forlist_cond25
forlist_cond25:
    %t83 = load i64, ptr %t9
    %t85 = icmp slt i64 %t83, %t81
    %t84 = zext i1 %t85 to i32
    %t86 = icmp ne i32 %t84, 0
    br i1 %t86, label %forlist_body26, label %forlist_end27
forlist_body26:
    %t89 = icmp eq i64 %t80, 0
    %t88 = zext i1 %t89 to i32
    %t90 = icmp ne i32 %t88, 0
    br i1 %t90, label %forstr_b29, label %forstr_e30
forstr_b29:
    %t91 = add i64 %t82, %t83
    %t93 = inttoptr i64 %t91 to ptr
    %t94 = load i8, ptr %t93
    %t92 = zext i8 %t94 to i32
    %t95 = zext i32 %t92 to i64
    %t96 = mul i64 %t95, 24
    %t97 = add i64 ptrtoint (ptr @nox_ascii_chars to i64), %t96
    %t98 = add i64 %t97, 16
    br label %forstr_ch31
forstr_e30:
    %t99 = shl i64 %t83, 3
    %t100 = add i64 %t80, 16
    %t102 = inttoptr i64 %t100 to ptr
    %t101 = load i64, ptr %t102, !tbaa !6
    %t103 = add i64 %t101, %t99
    %t105 = inttoptr i64 %t103 to ptr
    %t104 = load i64, ptr %t105, !tbaa !2
    br label %forstr_ch31
forstr_ch31:
    %t87 = phi i64 [ %t98, %forstr_b29 ], [ %t104, %forstr_e30 ]
    store i64 %t87, ptr %t7
    %t106 = load i64, ptr %t7
    %t107 = add i64 ptrtoint (ptr @str95 to i64), 16
    %t111 = inttoptr i64 %t106 to ptr
    %t112 = load i8, ptr %t111
    %t110 = zext i8 %t112 to i32
    %t114 = icmp ne i32 %t110, 92
    %t113 = zext i1 %t114 to i32
    %t115 = icmp ne i32 %t113, 0
    br i1 %t115, label %streq_false34, label %streq_next36
streq_next36:
    %t116 = sub i64 %t106, 8
    %t118 = inttoptr i64 %t116 to ptr
    %t117 = load i64, ptr %t118
    %t119 = and i64 %t117, 4503599627370495
    %t121 = icmp eq i64 %t119, 1
    %t120 = zext i1 %t121 to i32
    %t122 = icmp ne i32 %t120, 0
    br i1 %t122, label %streq_true33, label %streq_false34
streq_true33:
    store i64 1, ptr %t109
    br label %streq_join35
streq_false34:
    store i64 0, ptr %t109
    br label %streq_join35
streq_join35:
    %t123 = load i64, ptr %t109
    %t125 = icmp ne i64 %t123, 0
    %t124 = zext i1 %t125 to i32
    %t126 = icmp ne i32 %t124, 0
    br i1 %t126, label %if_then37, label %if_elif38
if_then37:
    %t127 = add i64 ptrtoint (ptr @str96 to i64), 16
    %t128 = load i64, ptr %t3
    %t131 = icmp eq i64 %t128, 0
    %t130 = zext i1 %t131 to i32
    %t132 = icmp ne i32 %t130, 0
    br i1 %t132, label %sapp_slow43, label %sapp_hdr39
sapp_hdr39:
    %t133 = sub i64 %t128, 8
    %t135 = inttoptr i64 %t133 to ptr
    %t134 = load i64, ptr %t135
    %t136 = lshr i64 %t134, 61
    %t138 = icmp eq i64 %t136, 1
    %t137 = zext i1 %t138 to i32
    %t139 = lshr i64 %t134, 52
    %t140 = and i64 %t139, 511
    %t142 = icmp ne i64 %t140, 0
    %t141 = zext i1 %t142 to i32
    %t143 = and i32 %t137, %t141
    %t144 = icmp ne i32 %t143, 0
    br i1 %t144, label %sapp_rc40, label %sapp_slow43
sapp_rc40:
    %t145 = sub i64 %t128, 16
    %t147 = inttoptr i64 %t145 to ptr
    %t146 = load atomic i64, ptr %t147 acquire, align 8
    %t149 = icmp eq i64 %t146, 1
    %t148 = zext i1 %t149 to i32
    %t150 = icmp ne i32 %t148, 0
    br i1 %t150, label %sapp_cap41, label %sapp_slow43
sapp_cap41:
    %t151 = and i64 %t134, 4503599627370495
    %t152 = add i64 %t151, 11
    %t153 = shl i64 1, %t140
    %t155 = icmp ule i64 %t152, %t153
    %t154 = zext i1 %t155 to i32
    %t156 = icmp ne i32 %t154, 0
    br i1 %t156, label %sapp_fast42, label %sapp_slow43
sapp_fast42:
    %t157 = add i64 %t128, %t151
    %t158 = inttoptr i64 %t157 to ptr
    %t159 = trunc i32 92 to i8
    store i8 %t159, ptr %t158
    %t160 = add i64 %t157, 1
    %t161 = inttoptr i64 %t160 to ptr
    %t162 = trunc i32 92 to i8
    store i8 %t162, ptr %t161
    %t163 = add i64 %t157, 2
    %t164 = inttoptr i64 %t163 to ptr
    %t165 = trunc i32 0 to i8
    store i8 %t165, ptr %t164
    %t166 = add i64 %t134, 2
    %t167 = inttoptr i64 %t133 to ptr
    store i64 %t166, ptr %t167
    br label %sapp_done44
sapp_slow43:
    %t168 = call i64 @nox_str_append(i64 %rt, i64 %t128, i64 %t127)
    br label %sapp_done44
sapp_done44:
    %t129 = phi i64 [ %t128, %sapp_fast42 ], [ %t168, %sapp_slow43 ]
    store i64 %t129, ptr %t3
    br label %if_end32
if_elif38:
    %t169 = load i64, ptr %t7
    %t170 = add i64 ptrtoint (ptr @str97 to i64), 16
    %t174 = inttoptr i64 %t169 to ptr
    %t175 = load i8, ptr %t174
    %t173 = zext i8 %t175 to i32
    %t177 = icmp ne i32 %t173, 9
    %t176 = zext i1 %t177 to i32
    %t178 = icmp ne i32 %t176, 0
    br i1 %t178, label %streq_false46, label %streq_next48
streq_next48:
    %t179 = sub i64 %t169, 8
    %t181 = inttoptr i64 %t179 to ptr
    %t180 = load i64, ptr %t181
    %t182 = and i64 %t180, 4503599627370495
    %t184 = icmp eq i64 %t182, 1
    %t183 = zext i1 %t184 to i32
    %t185 = icmp ne i32 %t183, 0
    br i1 %t185, label %streq_true45, label %streq_false46
streq_true45:
    store i64 1, ptr %t172
    br label %streq_join47
streq_false46:
    store i64 0, ptr %t172
    br label %streq_join47
streq_join47:
    %t186 = load i64, ptr %t172
    %t188 = icmp ne i64 %t186, 0
    %t187 = zext i1 %t188 to i32
    %t189 = icmp ne i32 %t187, 0
    br i1 %t189, label %if_elif_body49, label %if_elif50
if_elif_body49:
    %t190 = add i64 ptrtoint (ptr @str98 to i64), 16
    %t191 = load i64, ptr %t3
    %t194 = icmp eq i64 %t191, 0
    %t193 = zext i1 %t194 to i32
    %t195 = icmp ne i32 %t193, 0
    br i1 %t195, label %sapp_slow55, label %sapp_hdr51
sapp_hdr51:
    %t196 = sub i64 %t191, 8
    %t198 = inttoptr i64 %t196 to ptr
    %t197 = load i64, ptr %t198
    %t199 = lshr i64 %t197, 61
    %t201 = icmp eq i64 %t199, 1
    %t200 = zext i1 %t201 to i32
    %t202 = lshr i64 %t197, 52
    %t203 = and i64 %t202, 511
    %t205 = icmp ne i64 %t203, 0
    %t204 = zext i1 %t205 to i32
    %t206 = and i32 %t200, %t204
    %t207 = icmp ne i32 %t206, 0
    br i1 %t207, label %sapp_rc52, label %sapp_slow55
sapp_rc52:
    %t208 = sub i64 %t191, 16
    %t210 = inttoptr i64 %t208 to ptr
    %t209 = load atomic i64, ptr %t210 acquire, align 8
    %t212 = icmp eq i64 %t209, 1
    %t211 = zext i1 %t212 to i32
    %t213 = icmp ne i32 %t211, 0
    br i1 %t213, label %sapp_cap53, label %sapp_slow55
sapp_cap53:
    %t214 = and i64 %t197, 4503599627370495
    %t215 = add i64 %t214, 11
    %t216 = shl i64 1, %t203
    %t218 = icmp ule i64 %t215, %t216
    %t217 = zext i1 %t218 to i32
    %t219 = icmp ne i32 %t217, 0
    br i1 %t219, label %sapp_fast54, label %sapp_slow55
sapp_fast54:
    %t220 = add i64 %t191, %t214
    %t221 = inttoptr i64 %t220 to ptr
    %t222 = trunc i32 92 to i8
    store i8 %t222, ptr %t221
    %t223 = add i64 %t220, 1
    %t224 = inttoptr i64 %t223 to ptr
    %t225 = trunc i32 116 to i8
    store i8 %t225, ptr %t224
    %t226 = add i64 %t220, 2
    %t227 = inttoptr i64 %t226 to ptr
    %t228 = trunc i32 0 to i8
    store i8 %t228, ptr %t227
    %t229 = add i64 %t197, 2
    %t230 = inttoptr i64 %t196 to ptr
    store i64 %t229, ptr %t230
    br label %sapp_done56
sapp_slow55:
    %t231 = call i64 @nox_str_append(i64 %rt, i64 %t191, i64 %t190)
    br label %sapp_done56
sapp_done56:
    %t192 = phi i64 [ %t191, %sapp_fast54 ], [ %t231, %sapp_slow55 ]
    store i64 %t192, ptr %t3
    br label %if_end32
if_elif50:
    %t232 = load i64, ptr %t7
    %t233 = add i64 ptrtoint (ptr @str99 to i64), 16
    %t237 = inttoptr i64 %t232 to ptr
    %t238 = load i8, ptr %t237
    %t236 = zext i8 %t238 to i32
    %t240 = icmp ne i32 %t236, 10
    %t239 = zext i1 %t240 to i32
    %t241 = icmp ne i32 %t239, 0
    br i1 %t241, label %streq_false58, label %streq_next60
streq_next60:
    %t242 = sub i64 %t232, 8
    %t244 = inttoptr i64 %t242 to ptr
    %t243 = load i64, ptr %t244
    %t245 = and i64 %t243, 4503599627370495
    %t247 = icmp eq i64 %t245, 1
    %t246 = zext i1 %t247 to i32
    %t248 = icmp ne i32 %t246, 0
    br i1 %t248, label %streq_true57, label %streq_false58
streq_true57:
    store i64 1, ptr %t235
    br label %streq_join59
streq_false58:
    store i64 0, ptr %t235
    br label %streq_join59
streq_join59:
    %t249 = load i64, ptr %t235
    %t251 = icmp ne i64 %t249, 0
    %t250 = zext i1 %t251 to i32
    %t252 = icmp ne i32 %t250, 0
    br i1 %t252, label %if_elif_body61, label %if_else62
if_elif_body61:
    %t253 = add i64 ptrtoint (ptr @str100 to i64), 16
    %t254 = load i64, ptr %t3
    %t257 = icmp eq i64 %t254, 0
    %t256 = zext i1 %t257 to i32
    %t258 = icmp ne i32 %t256, 0
    br i1 %t258, label %sapp_slow67, label %sapp_hdr63
sapp_hdr63:
    %t259 = sub i64 %t254, 8
    %t261 = inttoptr i64 %t259 to ptr
    %t260 = load i64, ptr %t261
    %t262 = lshr i64 %t260, 61
    %t264 = icmp eq i64 %t262, 1
    %t263 = zext i1 %t264 to i32
    %t265 = lshr i64 %t260, 52
    %t266 = and i64 %t265, 511
    %t268 = icmp ne i64 %t266, 0
    %t267 = zext i1 %t268 to i32
    %t269 = and i32 %t263, %t267
    %t270 = icmp ne i32 %t269, 0
    br i1 %t270, label %sapp_rc64, label %sapp_slow67
sapp_rc64:
    %t271 = sub i64 %t254, 16
    %t273 = inttoptr i64 %t271 to ptr
    %t272 = load atomic i64, ptr %t273 acquire, align 8
    %t275 = icmp eq i64 %t272, 1
    %t274 = zext i1 %t275 to i32
    %t276 = icmp ne i32 %t274, 0
    br i1 %t276, label %sapp_cap65, label %sapp_slow67
sapp_cap65:
    %t277 = and i64 %t260, 4503599627370495
    %t278 = add i64 %t277, 11
    %t279 = shl i64 1, %t266
    %t281 = icmp ule i64 %t278, %t279
    %t280 = zext i1 %t281 to i32
    %t282 = icmp ne i32 %t280, 0
    br i1 %t282, label %sapp_fast66, label %sapp_slow67
sapp_fast66:
    %t283 = add i64 %t254, %t277
    %t284 = inttoptr i64 %t283 to ptr
    %t285 = trunc i32 92 to i8
    store i8 %t285, ptr %t284
    %t286 = add i64 %t283, 1
    %t287 = inttoptr i64 %t286 to ptr
    %t288 = trunc i32 110 to i8
    store i8 %t288, ptr %t287
    %t289 = add i64 %t283, 2
    %t290 = inttoptr i64 %t289 to ptr
    %t291 = trunc i32 0 to i8
    store i8 %t291, ptr %t290
    %t292 = add i64 %t260, 2
    %t293 = inttoptr i64 %t259 to ptr
    store i64 %t292, ptr %t293
    br label %sapp_done68
sapp_slow67:
    %t294 = call i64 @nox_str_append(i64 %rt, i64 %t254, i64 %t253)
    br label %sapp_done68
sapp_done68:
    %t255 = phi i64 [ %t254, %sapp_fast66 ], [ %t294, %sapp_slow67 ]
    store i64 %t255, ptr %t3
    br label %if_end32
if_else62:
    %t295 = load i64, ptr %t7
    %t296 = load i64, ptr %t3
    %t297 = call i64 @nox_str_append(i64 %rt, i64 %t296, i64 %t295)
    store i64 %t297, ptr %t3
    br label %if_end32
if_end32:
    br label %forlist_step28
forlist_step28:
    %t298 = load i64, ptr %t9
    %t299 = add i64 %t298, 1
    store i64 %t299, ptr %t9
    br label %forlist_cond25
forlist_end27:
    %t300 = load i64, ptr %t3
    %t301 = load i64, ptr %t5
    %t303 = icmp eq i64 %t301, 0
    %t302 = zext i1 %t303 to i32
    %t304 = icmp ne i32 %t302, 0
    br i1 %t304, label %release_skip70, label %release69
release69:
    call void @List_str_release(i64 %rt, i64 %t301)
    br label %release_done71
release_skip70:
    br label %release_done71
release_done71:
    store i64 0, ptr %t5
    %t305 = load i64, ptr %t11
    %t307 = icmp eq i64 %t305, 0
    %t306 = zext i1 %t307 to i32
    %t308 = icmp ne i32 %t306, 0
    br i1 %t308, label %release_skip73, label %release72
release72:
    %t309 = sub i64 %t305, 16
    %t311 = inttoptr i64 %t309 to ptr
    %t310 = load atomic i64, ptr %t311 monotonic, align 8
    %t313 = icmp sge i64 %t310, 536870912
    %t312 = zext i1 %t313 to i32
    %t314 = icmp ne i32 %t312, 0
    br i1 %t314, label %str_free_done77, label %str_rel_atomic78
str_rel_atomic78:
    %t315 = sub i64 %t305, 16
    %t316 = inttoptr i64 %t315 to ptr
    %t317 = load i64, ptr %t316, align 8
    %t318 = sub i64 %t317, 1
    store i64 %t318, ptr %t316, align 8
    %t320 = icmp sle i64 %t318, 0
    %t319 = zext i1 %t320 to i32
    %t321 = icmp ne i32 %t319, 0
    br i1 %t321, label %str_free75, label %str_free_skip76
str_free75:
    call void @nox_str_free_now(i64 %rt, i64 %t305)
    br label %str_free_done77
str_free_skip76:
    br label %str_free_done77
str_free_done77:
    br label %release_done74
release_skip73:
    br label %release_done74
release_done74:
    store i64 0, ptr %t11
    ret i64 %t300
after_return79:
    %t322 = load i64, ptr %t3
    %t324 = icmp eq i64 %t322, 0
    %t323 = zext i1 %t324 to i32
    %t325 = icmp ne i32 %t323, 0
    br i1 %t325, label %release_skip81, label %release80
release80:
    %t326 = sub i64 %t322, 16
    %t328 = inttoptr i64 %t326 to ptr
    %t327 = load atomic i64, ptr %t328 monotonic, align 8
    %t330 = icmp sge i64 %t327, 536870912
    %t329 = zext i1 %t330 to i32
    %t331 = icmp ne i32 %t329, 0
    br i1 %t331, label %str_free_done85, label %str_rel_atomic86
str_rel_atomic86:
    %t332 = sub i64 %t322, 16
    %t333 = inttoptr i64 %t332 to ptr
    %t334 = load i64, ptr %t333, align 8
    %t335 = sub i64 %t334, 1
    store i64 %t335, ptr %t333, align 8
    %t337 = icmp sle i64 %t335, 0
    %t336 = zext i1 %t337 to i32
    %t338 = icmp ne i32 %t336, 0
    br i1 %t338, label %str_free83, label %str_free_skip84
str_free83:
    call void @nox_str_free_now(i64 %rt, i64 %t322)
    br label %str_free_done85
str_free_skip84:
    br label %str_free_done85
str_free_done85:
    br label %release_done82
release_skip81:
    br label %release_done82
release_done82:
    store i64 0, ptr %t3
    %t339 = load i64, ptr %t5
    %t341 = icmp eq i64 %t339, 0
    %t340 = zext i1 %t341 to i32
    %t342 = icmp ne i32 %t340, 0
    br i1 %t342, label %release_skip88, label %release87
release87:
    call void @List_str_release(i64 %rt, i64 %t339)
    br label %release_done89
release_skip88:
    br label %release_done89
release_done89:
    store i64 0, ptr %t5
    %t343 = load i64, ptr %t11
    %t345 = icmp eq i64 %t343, 0
    %t344 = zext i1 %t345 to i32
    %t346 = icmp ne i32 %t344, 0
    br i1 %t346, label %release_skip91, label %release90
release90:
    %t347 = sub i64 %t343, 16
    %t349 = inttoptr i64 %t347 to ptr
    %t348 = load atomic i64, ptr %t349 monotonic, align 8
    %t351 = icmp sge i64 %t348, 536870912
    %t350 = zext i1 %t351 to i32
    %t352 = icmp ne i32 %t350, 0
    br i1 %t352, label %str_free_done95, label %str_rel_atomic96
str_rel_atomic96:
    %t353 = sub i64 %t343, 16
    %t354 = inttoptr i64 %t353 to ptr
    %t355 = load i64, ptr %t354, align 8
    %t356 = sub i64 %t355, 1
    store i64 %t356, ptr %t354, align 8
    %t358 = icmp sle i64 %t356, 0
    %t357 = zext i1 %t358 to i32
    %t359 = icmp ne i32 %t357, 0
    br i1 %t359, label %str_free93, label %str_free_skip94
str_free93:
    call void @nox_str_free_now(i64 %rt, i64 %t343)
    br label %str_free_done95
str_free_skip94:
    br label %str_free_done95
str_free_done95:
    br label %release_done92
release_skip91:
    br label %release_done92
release_done92:
    store i64 0, ptr %t11
    br label %fn_end97
fn_end97:
    ret i64 0
}
define void @nox_build__fail(i64 %rt, i64 %p_msg) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [48 x i8], align 8
    store i64 %p_msg, ptr %t1
    %t6 = add i64 ptrtoint (ptr @str101 to i64), 16
    %t8 = ptrtoint ptr %t5 to i64
    %t7 = add i64 %t8, 0
    %t9 = inttoptr i64 %t7 to ptr
    store i64 0, ptr %t9
    %t11 = ptrtoint ptr %t5 to i64
    %t10 = add i64 %t11, 8
    %t12 = inttoptr i64 %t10 to ptr
    store i64 %t6, ptr %t12
    %t13 = load i64, ptr %t1
    %t15 = ptrtoint ptr %t5 to i64
    %t14 = add i64 %t15, 16
    %t16 = inttoptr i64 %t14 to ptr
    store i64 0, ptr %t16
    %t18 = ptrtoint ptr %t5 to i64
    %t17 = add i64 %t18, 24
    %t19 = inttoptr i64 %t17 to ptr
    store i64 %t13, ptr %t19
    %t20 = add i64 ptrtoint (ptr @str102 to i64), 16
    %t22 = ptrtoint ptr %t5 to i64
    %t21 = add i64 %t22, 32
    %t23 = inttoptr i64 %t21 to ptr
    store i64 0, ptr %t23
    %t25 = ptrtoint ptr %t5 to i64
    %t24 = add i64 %t25, 40
    %t26 = inttoptr i64 %t24 to ptr
    store i64 %t20, ptr %t26
    %t28 = ptrtoint ptr %t5 to i64
    %t27 = call i64 @nox_str_concat_n(i64 %rt, i64 %t28, i64 3)
    call void @nox_os_write_stderr(i64 %rt, i64 %t27)
    %t30 = icmp eq i64 %t27, 0
    %t29 = zext i1 %t30 to i32
    %t31 = icmp ne i32 %t29, 0
    br i1 %t31, label %release_skip1, label %release0
release0:
    %t32 = sub i64 %t27, 16
    %t34 = inttoptr i64 %t32 to ptr
    %t33 = load atomic i64, ptr %t34 monotonic, align 8
    %t36 = icmp sge i64 %t33, 536870912
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t38 = sub i64 %t27, 16
    %t39 = inttoptr i64 %t38 to ptr
    %t40 = load i64, ptr %t39, align 8
    %t41 = sub i64 %t40, 1
    store i64 %t41, ptr %t39, align 8
    %t43 = icmp sle i64 %t41, 0
    %t42 = zext i1 %t43 to i32
    %t44 = icmp ne i32 %t42, 0
    br i1 %t44, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t27)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t45 = sub i64 %rt, 48
    %t47 = inttoptr i64 %t45 to ptr
    %t48 = load i8, ptr %t47, !tbaa !8
    %t46 = zext i8 %t48 to i32
    %t49 = sub i64 %rt, 64
    %t51 = inttoptr i64 %t49 to ptr
    %t50 = load i64, ptr %t51, !tbaa !8
    %t52 = icmp ne i32 %t46, 0
    br i1 %t52, label %exc_slow7, label %exc_fast8
exc_fast8:
    %t54 = icmp ne i64 %t50, 0
    %t53 = zext i1 %t54 to i32
    br label %exc_done9
exc_slow7:
    %t55 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done9
exc_done9:
    %t56 = phi i32 [ %t53, %exc_fast8 ], [ %t55, %exc_slow7 ]
    %t57 = icmp ne i32 %t56, 0
    br i1 %t57, label %exc_propagate10, label %exc_continue11
exc_propagate10:
    ret void
exc_continue11:
    store i64 1, ptr %t3
    %t58 = load i64, ptr %t3
    call void @nox_os_exit_raw(i64 %t58)
    br label %inline_done12
inline_done12:
    br label %fn_end13
fn_end13:
    ret void
}
define void @nox_build__finish(i64 %rt, i64 %p_b) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    store i64 0, ptr %t3
    store i64 0, ptr %t5
    store i64 %p_b, ptr %t1
    %t10 = call i64 @nox_globals_get(i64 %rt)
    %t11 = add i64 %t10, 0
    %t13 = inttoptr i64 %t11 to ptr
    %t12 = load i64, ptr %t13
    %t14 = add i64 ptrtoint (ptr @str103 to i64), 16
    %t15 = call i64 @nox_str_concat(i64 %rt, i64 %t12, i64 %t14)
    %t16 = load i64, ptr %t3
    %t18 = icmp eq i64 %t16, 0
    %t17 = zext i1 %t18 to i32
    %t19 = icmp ne i32 %t17, 0
    br i1 %t19, label %release_skip1, label %release0
release0:
    %t20 = sub i64 %t16, 16
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load atomic i64, ptr %t22 monotonic, align 8
    %t24 = icmp sge i64 %t21, 536870912
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t26 = sub i64 %t16, 16
    %t27 = inttoptr i64 %t26 to ptr
    %t28 = load i64, ptr %t27, align 8
    %t29 = sub i64 %t28, 1
    store i64 %t29, ptr %t27, align 8
    %t31 = icmp sle i64 %t29, 0
    %t30 = zext i1 %t31 to i32
    %t32 = icmp ne i32 %t30, 0
    br i1 %t32, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t16)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    store i64 0, ptr %t3
    store i64 %t15, ptr %t3
    %t33 = load i64, ptr %t1
    %t34 = add i64 %t33, 8
    %t36 = inttoptr i64 %t34 to ptr
    %t35 = load i64, ptr %t36
    %t38 = icmp eq i64 %t35, 0
    %t37 = zext i1 %t38 to i32
    %t39 = icmp ne i32 %t37, 0
    br i1 %t39, label %retain_skip8, label %retain7
retain7:
    %t40 = sub i64 %t35, 8
    %t41 = inttoptr i64 %t40 to ptr
    %t42 = load i64, ptr %t41, align 8
    %t43 = add i64 %t42, 1
    store i64 %t43, ptr %t41, align 8
    br label %retain_done9
retain_skip8:
    br label %retain_done9
retain_done9:
    %t44 = load i64, ptr %t5
    %t46 = icmp eq i64 %t44, 0
    %t45 = zext i1 %t46 to i32
    %t47 = icmp ne i32 %t45, 0
    br i1 %t47, label %release_skip11, label %release10
release10:
    call void @List_str_release(i64 %rt, i64 %t44)
    br label %release_done12
release_skip11:
    br label %release_done12
release_done12:
    store i64 0, ptr %t5
    store i64 %t35, ptr %t5
    store i64 0, ptr %t9
    %t48 = load i64, ptr %t5
    %t50 = inttoptr i64 %t48 to ptr
    %t49 = load i64, ptr %t50
    br label %forlist_cond13
forlist_cond13:
    %t51 = load i64, ptr %t9
    %t53 = icmp slt i64 %t51, %t49
    %t52 = zext i1 %t53 to i32
    %t54 = icmp ne i32 %t52, 0
    br i1 %t54, label %forlist_body14, label %forlist_end15
forlist_body14:
    %t55 = shl i64 %t51, 3
    %t56 = add i64 %t48, 16
    %t58 = inttoptr i64 %t56 to ptr
    %t57 = load i64, ptr %t58, !tbaa !6
    %t59 = add i64 %t57, %t55
    %t61 = inttoptr i64 %t59 to ptr
    %t60 = load i64, ptr %t61, !tbaa !2
    store i64 %t60, ptr %t7
    %t62 = load i64, ptr %t7
    %t63 = add i64 ptrtoint (ptr @str104 to i64), 16
    %t64 = load i64, ptr %t3
    %t65 = call i64 @nox_str_append(i64 %rt, i64 %t64, i64 %t62)
    %t68 = icmp eq i64 %t65, 0
    %t67 = zext i1 %t68 to i32
    %t69 = icmp ne i32 %t67, 0
    br i1 %t69, label %sapp_slow21, label %sapp_hdr17
sapp_hdr17:
    %t70 = sub i64 %t65, 8
    %t72 = inttoptr i64 %t70 to ptr
    %t71 = load i64, ptr %t72
    %t73 = lshr i64 %t71, 61
    %t75 = icmp eq i64 %t73, 1
    %t74 = zext i1 %t75 to i32
    %t76 = lshr i64 %t71, 52
    %t77 = and i64 %t76, 511
    %t79 = icmp ne i64 %t77, 0
    %t78 = zext i1 %t79 to i32
    %t80 = and i32 %t74, %t78
    %t81 = icmp ne i32 %t80, 0
    br i1 %t81, label %sapp_rc18, label %sapp_slow21
sapp_rc18:
    %t82 = sub i64 %t65, 16
    %t84 = inttoptr i64 %t82 to ptr
    %t83 = load atomic i64, ptr %t84 acquire, align 8
    %t86 = icmp eq i64 %t83, 1
    %t85 = zext i1 %t86 to i32
    %t87 = icmp ne i32 %t85, 0
    br i1 %t87, label %sapp_cap19, label %sapp_slow21
sapp_cap19:
    %t88 = and i64 %t71, 4503599627370495
    %t89 = add i64 %t88, 10
    %t90 = shl i64 1, %t77
    %t92 = icmp ule i64 %t89, %t90
    %t91 = zext i1 %t92 to i32
    %t93 = icmp ne i32 %t91, 0
    br i1 %t93, label %sapp_fast20, label %sapp_slow21
sapp_fast20:
    %t94 = add i64 %t65, %t88
    %t95 = inttoptr i64 %t94 to ptr
    %t96 = trunc i32 10 to i8
    store i8 %t96, ptr %t95
    %t97 = add i64 %t94, 1
    %t98 = inttoptr i64 %t97 to ptr
    %t99 = trunc i32 0 to i8
    store i8 %t99, ptr %t98
    %t100 = add i64 %t71, 1
    %t101 = inttoptr i64 %t70 to ptr
    store i64 %t100, ptr %t101
    br label %sapp_done22
sapp_slow21:
    %t102 = call i64 @nox_str_append(i64 %rt, i64 %t65, i64 %t63)
    br label %sapp_done22
sapp_done22:
    %t66 = phi i64 [ %t65, %sapp_fast20 ], [ %t102, %sapp_slow21 ]
    store i64 %t66, ptr %t3
    br label %forlist_step16
forlist_step16:
    %t103 = load i64, ptr %t9
    %t104 = add i64 %t103, 1
    store i64 %t104, ptr %t9
    br label %forlist_cond13
forlist_end15:
    %t105 = load i64, ptr %t3
    call void @nox_os_write_stdout(i64 %rt, i64 %t105)
    %t106 = sub i64 %rt, 48
    %t108 = inttoptr i64 %t106 to ptr
    %t109 = load i8, ptr %t108, !tbaa !8
    %t107 = zext i8 %t109 to i32
    %t110 = sub i64 %rt, 64
    %t112 = inttoptr i64 %t110 to ptr
    %t111 = load i64, ptr %t112, !tbaa !8
    %t113 = icmp ne i32 %t107, 0
    br i1 %t113, label %exc_slow23, label %exc_fast24
exc_fast24:
    %t115 = icmp ne i64 %t111, 0
    %t114 = zext i1 %t115 to i32
    br label %exc_done25
exc_slow23:
    %t116 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done25
exc_done25:
    %t117 = phi i32 [ %t114, %exc_fast24 ], [ %t116, %exc_slow23 ]
    %t118 = icmp ne i32 %t117, 0
    br i1 %t118, label %exc_propagate26, label %exc_continue27
exc_propagate26:
    %t119 = load i64, ptr %t3
    %t121 = icmp eq i64 %t119, 0
    %t120 = zext i1 %t121 to i32
    %t122 = icmp ne i32 %t120, 0
    br i1 %t122, label %release_skip29, label %release28
release28:
    %t123 = sub i64 %t119, 16
    %t125 = inttoptr i64 %t123 to ptr
    %t124 = load atomic i64, ptr %t125 monotonic, align 8
    %t127 = icmp sge i64 %t124, 536870912
    %t126 = zext i1 %t127 to i32
    %t128 = icmp ne i32 %t126, 0
    br i1 %t128, label %str_free_done33, label %str_rel_atomic34
str_rel_atomic34:
    %t129 = sub i64 %t119, 16
    %t130 = inttoptr i64 %t129 to ptr
    %t131 = load i64, ptr %t130, align 8
    %t132 = sub i64 %t131, 1
    store i64 %t132, ptr %t130, align 8
    %t134 = icmp sle i64 %t132, 0
    %t133 = zext i1 %t134 to i32
    %t135 = icmp ne i32 %t133, 0
    br i1 %t135, label %str_free31, label %str_free_skip32
str_free31:
    call void @nox_str_free_now(i64 %rt, i64 %t119)
    br label %str_free_done33
str_free_skip32:
    br label %str_free_done33
str_free_done33:
    br label %release_done30
release_skip29:
    br label %release_done30
release_done30:
    store i64 0, ptr %t3
    %t136 = load i64, ptr %t5
    %t138 = icmp eq i64 %t136, 0
    %t137 = zext i1 %t138 to i32
    %t139 = icmp ne i32 %t137, 0
    br i1 %t139, label %release_skip36, label %release35
release35:
    call void @List_str_release(i64 %rt, i64 %t136)
    br label %release_done37
release_skip36:
    br label %release_done37
release_done37:
    store i64 0, ptr %t5
    ret void
exc_continue27:
    %t140 = load i64, ptr %t3
    %t142 = icmp eq i64 %t140, 0
    %t141 = zext i1 %t142 to i32
    %t143 = icmp ne i32 %t141, 0
    br i1 %t143, label %release_skip39, label %release38
release38:
    %t144 = sub i64 %t140, 16
    %t146 = inttoptr i64 %t144 to ptr
    %t145 = load atomic i64, ptr %t146 monotonic, align 8
    %t148 = icmp sge i64 %t145, 536870912
    %t147 = zext i1 %t148 to i32
    %t149 = icmp ne i32 %t147, 0
    br i1 %t149, label %str_free_done43, label %str_rel_atomic44
str_rel_atomic44:
    %t150 = sub i64 %t140, 16
    %t151 = inttoptr i64 %t150 to ptr
    %t152 = load i64, ptr %t151, align 8
    %t153 = sub i64 %t152, 1
    store i64 %t153, ptr %t151, align 8
    %t155 = icmp sle i64 %t153, 0
    %t154 = zext i1 %t155 to i32
    %t156 = icmp ne i32 %t154, 0
    br i1 %t156, label %str_free41, label %str_free_skip42
str_free41:
    call void @nox_str_free_now(i64 %rt, i64 %t140)
    br label %str_free_done43
str_free_skip42:
    br label %str_free_done43
str_free_done43:
    br label %release_done40
release_skip39:
    br label %release_done40
release_done40:
    store i64 0, ptr %t3
    %t157 = load i64, ptr %t5
    %t159 = icmp eq i64 %t157, 0
    %t158 = zext i1 %t159 to i32
    %t160 = icmp ne i32 %t158, 0
    br i1 %t160, label %release_skip46, label %release45
release45:
    call void @List_str_release(i64 %rt, i64 %t157)
    br label %release_done47
release_skip46:
    br label %release_done47
release_done47:
    store i64 0, ptr %t5
    br label %fn_end48
fn_end48:
    ret void
}
define void @build(i64 %rt, i64 %p_b) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t5 = alloca [8 x i8], align 8
    %t7 = alloca [8 x i8], align 8
    %t9 = alloca [8 x i8], align 8
    %t11 = alloca [8 x i8], align 8
    %t13 = alloca [8 x i8], align 8
    %t15 = alloca [8 x i8], align 8
    store i64 0, ptr %t3
    store i64 0, ptr %t5
    store i64 %p_b, ptr %t1
    %t16 = load i64, ptr %t1
    %t17 = add i64 ptrtoint (ptr @str105 to i64), 16
    %t18 = call i64 @nox_build_Build_module(i64 %rt, i64 %t16, i64 %t17)
    %t19 = sub i64 %rt, 48
    %t21 = inttoptr i64 %t19 to ptr
    %t22 = load i8, ptr %t21, !tbaa !8
    %t20 = zext i8 %t22 to i32
    %t23 = sub i64 %rt, 64
    %t25 = inttoptr i64 %t23 to ptr
    %t24 = load i64, ptr %t25, !tbaa !8
    %t26 = icmp ne i32 %t20, 0
    br i1 %t26, label %exc_slow0, label %exc_fast1
exc_fast1:
    %t28 = icmp ne i64 %t24, 0
    %t27 = zext i1 %t28 to i32
    br label %exc_done2
exc_slow0:
    %t29 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done2
exc_done2:
    %t30 = phi i32 [ %t27, %exc_fast1 ], [ %t29, %exc_slow0 ]
    %t31 = icmp ne i32 %t30, 0
    br i1 %t31, label %exc_propagate3, label %exc_continue4
exc_propagate3:
    %t32 = load i64, ptr %t3
    %t34 = icmp eq i64 %t32, 0
    %t33 = zext i1 %t34 to i32
    %t35 = icmp ne i32 %t33, 0
    br i1 %t35, label %release_skip6, label %release5
release5:
    call void @nox_build_Module_release(i64 %rt, i64 %t32)
    br label %release_done7
release_skip6:
    br label %release_done7
release_done7:
    store i64 0, ptr %t3
    %t36 = load i64, ptr %t5
    %t38 = icmp eq i64 %t36, 0
    %t37 = zext i1 %t38 to i32
    %t39 = icmp ne i32 %t37, 0
    br i1 %t39, label %release_skip9, label %release8
release8:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t36)
    br label %release_done10
release_skip9:
    br label %release_done10
release_done10:
    store i64 0, ptr %t5
    ret void
exc_continue4:
    %t40 = load i64, ptr %t3
    %t42 = icmp eq i64 %t40, 0
    %t41 = zext i1 %t42 to i32
    %t43 = icmp ne i32 %t41, 0
    br i1 %t43, label %release_skip12, label %release11
release11:
    call void @nox_build_Module_release(i64 %rt, i64 %t40)
    br label %release_done13
release_skip12:
    br label %release_done13
release_done13:
    store i64 0, ptr %t3
    store i64 %t18, ptr %t3
    %t44 = load i64, ptr %t3
    %t45 = add i64 ptrtoint (ptr @str106 to i64), 16
    %t46 = add i64 ptrtoint (ptr @str107 to i64), 16
    call void @nox_build_Module_add_str(i64 %rt, i64 %t44, i64 %t45, i64 %t46)
    %t47 = sub i64 %rt, 48
    %t49 = inttoptr i64 %t47 to ptr
    %t50 = load i8, ptr %t49, !tbaa !8
    %t48 = zext i8 %t50 to i32
    %t51 = sub i64 %rt, 64
    %t53 = inttoptr i64 %t51 to ptr
    %t52 = load i64, ptr %t53, !tbaa !8
    %t54 = icmp ne i32 %t48, 0
    br i1 %t54, label %exc_slow14, label %exc_fast15
exc_fast15:
    %t56 = icmp ne i64 %t52, 0
    %t55 = zext i1 %t56 to i32
    br label %exc_done16
exc_slow14:
    %t57 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done16
exc_done16:
    %t58 = phi i32 [ %t55, %exc_fast15 ], [ %t57, %exc_slow14 ]
    %t59 = icmp ne i32 %t58, 0
    br i1 %t59, label %exc_propagate17, label %exc_continue18
exc_propagate17:
    %t60 = load i64, ptr %t3
    %t62 = icmp eq i64 %t60, 0
    %t61 = zext i1 %t62 to i32
    %t63 = icmp ne i32 %t61, 0
    br i1 %t63, label %release_skip20, label %release19
release19:
    call void @nox_build_Module_release(i64 %rt, i64 %t60)
    br label %release_done21
release_skip20:
    br label %release_done21
release_done21:
    store i64 0, ptr %t3
    %t64 = load i64, ptr %t5
    %t66 = icmp eq i64 %t64, 0
    %t65 = zext i1 %t66 to i32
    %t67 = icmp ne i32 %t65, 0
    br i1 %t67, label %release_skip23, label %release22
release22:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t64)
    br label %release_done24
release_skip23:
    br label %release_done24
release_done24:
    store i64 0, ptr %t5
    ret void
exc_continue18:
    %t68 = load i64, ptr %t3
    %t69 = add i64 ptrtoint (ptr @str108 to i64), 16
    %t70 = add i64 ptrtoint (ptr @str109 to i64), 16
    call void @nox_build_Module_add_str(i64 %rt, i64 %t68, i64 %t69, i64 %t70)
    %t71 = sub i64 %rt, 48
    %t73 = inttoptr i64 %t71 to ptr
    %t74 = load i8, ptr %t73, !tbaa !8
    %t72 = zext i8 %t74 to i32
    %t75 = sub i64 %rt, 64
    %t77 = inttoptr i64 %t75 to ptr
    %t76 = load i64, ptr %t77, !tbaa !8
    %t78 = icmp ne i32 %t72, 0
    br i1 %t78, label %exc_slow25, label %exc_fast26
exc_fast26:
    %t80 = icmp ne i64 %t76, 0
    %t79 = zext i1 %t80 to i32
    br label %exc_done27
exc_slow25:
    %t81 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done27
exc_done27:
    %t82 = phi i32 [ %t79, %exc_fast26 ], [ %t81, %exc_slow25 ]
    %t83 = icmp ne i32 %t82, 0
    br i1 %t83, label %exc_propagate28, label %exc_continue29
exc_propagate28:
    %t84 = load i64, ptr %t3
    %t86 = icmp eq i64 %t84, 0
    %t85 = zext i1 %t86 to i32
    %t87 = icmp ne i32 %t85, 0
    br i1 %t87, label %release_skip31, label %release30
release30:
    call void @nox_build_Module_release(i64 %rt, i64 %t84)
    br label %release_done32
release_skip31:
    br label %release_done32
release_done32:
    store i64 0, ptr %t3
    %t88 = load i64, ptr %t5
    %t90 = icmp eq i64 %t88, 0
    %t89 = zext i1 %t90 to i32
    %t91 = icmp ne i32 %t89, 0
    br i1 %t91, label %release_skip34, label %release33
release33:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t88)
    br label %release_done35
release_skip34:
    br label %release_done35
release_done35:
    store i64 0, ptr %t5
    ret void
exc_continue29:
    %t92 = load i64, ptr %t1
    %t93 = add i64 ptrtoint (ptr @str110 to i64), 16
    %t94 = add i64 ptrtoint (ptr @str111 to i64), 16
    %t95 = call i64 @nox_build_Build_exe(i64 %rt, i64 %t92, i64 %t93, i64 %t94)
    %t96 = sub i64 %rt, 48
    %t98 = inttoptr i64 %t96 to ptr
    %t99 = load i8, ptr %t98, !tbaa !8
    %t97 = zext i8 %t99 to i32
    %t100 = sub i64 %rt, 64
    %t102 = inttoptr i64 %t100 to ptr
    %t101 = load i64, ptr %t102, !tbaa !8
    %t103 = icmp ne i32 %t97, 0
    br i1 %t103, label %exc_slow36, label %exc_fast37
exc_fast37:
    %t105 = icmp ne i64 %t101, 0
    %t104 = zext i1 %t105 to i32
    br label %exc_done38
exc_slow36:
    %t106 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done38
exc_done38:
    %t107 = phi i32 [ %t104, %exc_fast37 ], [ %t106, %exc_slow36 ]
    %t108 = icmp ne i32 %t107, 0
    br i1 %t108, label %exc_propagate39, label %exc_continue40
exc_propagate39:
    %t109 = load i64, ptr %t3
    %t111 = icmp eq i64 %t109, 0
    %t110 = zext i1 %t111 to i32
    %t112 = icmp ne i32 %t110, 0
    br i1 %t112, label %release_skip42, label %release41
release41:
    call void @nox_build_Module_release(i64 %rt, i64 %t109)
    br label %release_done43
release_skip42:
    br label %release_done43
release_done43:
    store i64 0, ptr %t3
    %t113 = load i64, ptr %t5
    %t115 = icmp eq i64 %t113, 0
    %t114 = zext i1 %t115 to i32
    %t116 = icmp ne i32 %t114, 0
    br i1 %t116, label %release_skip45, label %release44
release44:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t113)
    br label %release_done46
release_skip45:
    br label %release_done46
release_done46:
    store i64 0, ptr %t5
    ret void
exc_continue40:
    %t117 = load i64, ptr %t5
    %t119 = icmp eq i64 %t117, 0
    %t118 = zext i1 %t119 to i32
    %t120 = icmp ne i32 %t118, 0
    br i1 %t120, label %release_skip48, label %release47
release47:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t117)
    br label %release_done49
release_skip48:
    br label %release_done49
release_done49:
    store i64 0, ptr %t5
    store i64 %t95, ptr %t5
    %t121 = load i64, ptr %t5
    store i64 %t121, ptr %t7
    %t122 = load i64, ptr %t3
    store i64 %t122, ptr %t9
    %t123 = load i64, ptr %t7
    %t124 = add i64 %t123, 8
    %t126 = inttoptr i64 %t124 to ptr
    %t125 = load i64, ptr %t126
    %t127 = add i64 ptrtoint (ptr @str112 to i64), 16
    %t128 = load i64, ptr %t7
    %t129 = add i64 %t128, 16
    %t131 = inttoptr i64 %t129 to ptr
    %t130 = load i64, ptr %t131
    %t132 = load i64, ptr %t9
    %t133 = add i64 %t132, 16
    %t135 = inttoptr i64 %t133 to ptr
    %t134 = load i64, ptr %t135
    %t136 = call i64 @nox_int_to_str(i64 %rt, i64 %t134)
    call void @nox_build_Build_edge(i64 %rt, i64 %t125, i64 %t127, i64 %t130, i64 %t136)
    %t138 = icmp eq i64 %t136, 0
    %t137 = zext i1 %t138 to i32
    %t139 = icmp ne i32 %t137, 0
    br i1 %t139, label %release_skip52, label %release51
release51:
    %t140 = sub i64 %t136, 16
    %t142 = inttoptr i64 %t140 to ptr
    %t141 = load atomic i64, ptr %t142 monotonic, align 8
    %t144 = icmp sge i64 %t141, 536870912
    %t143 = zext i1 %t144 to i32
    %t145 = icmp ne i32 %t143, 0
    br i1 %t145, label %str_free_done56, label %str_rel_atomic57
str_rel_atomic57:
    %t146 = sub i64 %t136, 16
    %t147 = inttoptr i64 %t146 to ptr
    %t148 = load i64, ptr %t147, align 8
    %t149 = sub i64 %t148, 1
    store i64 %t149, ptr %t147, align 8
    %t151 = icmp sle i64 %t149, 0
    %t150 = zext i1 %t151 to i32
    %t152 = icmp ne i32 %t150, 0
    br i1 %t152, label %str_free54, label %str_free_skip55
str_free54:
    call void @nox_str_free_now(i64 %rt, i64 %t136)
    br label %str_free_done56
str_free_skip55:
    br label %str_free_done56
str_free_done56:
    br label %release_done53
release_skip52:
    br label %release_done53
release_done53:
    %t153 = sub i64 %rt, 48
    %t155 = inttoptr i64 %t153 to ptr
    %t156 = load i8, ptr %t155, !tbaa !8
    %t154 = zext i8 %t156 to i32
    %t157 = sub i64 %rt, 64
    %t159 = inttoptr i64 %t157 to ptr
    %t158 = load i64, ptr %t159, !tbaa !8
    %t160 = icmp ne i32 %t154, 0
    br i1 %t160, label %exc_slow58, label %exc_fast59
exc_fast59:
    %t162 = icmp ne i64 %t158, 0
    %t161 = zext i1 %t162 to i32
    br label %exc_done60
exc_slow58:
    %t163 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done60
exc_done60:
    %t164 = phi i32 [ %t161, %exc_fast59 ], [ %t163, %exc_slow58 ]
    %t165 = icmp ne i32 %t164, 0
    br i1 %t165, label %exc_propagate61, label %exc_continue62
exc_propagate61:
    %t166 = load i64, ptr %t5
    %t168 = icmp eq i64 %t166, 0
    %t167 = zext i1 %t168 to i32
    %t169 = icmp ne i32 %t167, 0
    br i1 %t169, label %release_skip64, label %release63
release63:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t166)
    br label %release_done65
release_skip64:
    br label %release_done65
release_done65:
    store i64 0, ptr %t5
    ret void
exc_continue62:
    br label %inline_done50
inline_done50:
    %t170 = load i64, ptr %t1
    store i64 %t170, ptr %t11
    %t171 = load i64, ptr %t5
    store i64 %t171, ptr %t13
    %t172 = load i64, ptr %t11
    %t173 = add i64 ptrtoint (ptr @str113 to i64), 16
    %t174 = call i64 @nox_rc_alloc(i64 %rt, i64 24)
    %t175 = inttoptr i64 %t174 to ptr
    store i64 0, ptr %t175
    %t176 = add i64 %t174, 8
    %t177 = inttoptr i64 %t176 to ptr
    store i64 0, ptr %t177
    %t178 = add i64 %t174, 24
    %t179 = add i64 %t174, 16
    %t180 = inttoptr i64 %t179 to ptr
    store i64 %t178, ptr %t180
    %t181 = call i64 @nox_build_Build_node(i64 %rt, i64 %t172, i64 %t173, i64 %t174)
    %t183 = icmp eq i64 %t174, 0
    %t182 = zext i1 %t183 to i32
    %t184 = icmp ne i32 %t182, 0
    br i1 %t184, label %release_skip68, label %release67
release67:
    call void @List_str_release(i64 %rt, i64 %t174)
    br label %release_done69
release_skip68:
    br label %release_done69
release_done69:
    %t185 = sub i64 %rt, 48
    %t187 = inttoptr i64 %t185 to ptr
    %t188 = load i8, ptr %t187, !tbaa !8
    %t186 = zext i8 %t188 to i32
    %t189 = sub i64 %rt, 64
    %t191 = inttoptr i64 %t189 to ptr
    %t190 = load i64, ptr %t191, !tbaa !8
    %t192 = icmp ne i32 %t186, 0
    br i1 %t192, label %exc_slow70, label %exc_fast71
exc_fast71:
    %t194 = icmp ne i64 %t190, 0
    %t193 = zext i1 %t194 to i32
    br label %exc_done72
exc_slow70:
    %t195 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done72
exc_done72:
    %t196 = phi i32 [ %t193, %exc_fast71 ], [ %t195, %exc_slow70 ]
    %t197 = icmp ne i32 %t196, 0
    br i1 %t197, label %exc_propagate73, label %exc_continue74
exc_propagate73:
    %t198 = load i64, ptr %t3
    %t200 = icmp eq i64 %t198, 0
    %t199 = zext i1 %t200 to i32
    %t201 = icmp ne i32 %t199, 0
    br i1 %t201, label %release_skip76, label %release75
release75:
    call void @nox_build_Module_release(i64 %rt, i64 %t198)
    br label %release_done77
release_skip76:
    br label %release_done77
release_done77:
    store i64 0, ptr %t3
    %t202 = load i64, ptr %t5
    %t204 = icmp eq i64 %t202, 0
    %t203 = zext i1 %t204 to i32
    %t205 = icmp ne i32 %t203, 0
    br i1 %t205, label %release_skip79, label %release78
release78:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t202)
    br label %release_done80
release_skip79:
    br label %release_done80
release_done80:
    store i64 0, ptr %t5
    ret void
exc_continue74:
    store i64 %t181, ptr %t15
    %t206 = load i64, ptr %t11
    %t207 = add i64 ptrtoint (ptr @str114 to i64), 16
    %t208 = load i64, ptr %t15
    %t209 = load i64, ptr %t13
    %t210 = add i64 %t209, 16
    %t212 = inttoptr i64 %t210 to ptr
    %t211 = load i64, ptr %t212
    %t213 = call i64 @nox_int_to_str(i64 %rt, i64 %t211)
    call void @nox_build_Build_edge(i64 %rt, i64 %t206, i64 %t207, i64 %t208, i64 %t213)
    %t215 = icmp eq i64 %t213, 0
    %t214 = zext i1 %t215 to i32
    %t216 = icmp ne i32 %t214, 0
    br i1 %t216, label %release_skip82, label %release81
release81:
    %t217 = sub i64 %t213, 16
    %t219 = inttoptr i64 %t217 to ptr
    %t218 = load atomic i64, ptr %t219 monotonic, align 8
    %t221 = icmp sge i64 %t218, 536870912
    %t220 = zext i1 %t221 to i32
    %t222 = icmp ne i32 %t220, 0
    br i1 %t222, label %str_free_done86, label %str_rel_atomic87
str_rel_atomic87:
    %t223 = sub i64 %t213, 16
    %t224 = inttoptr i64 %t223 to ptr
    %t225 = load i64, ptr %t224, align 8
    %t226 = sub i64 %t225, 1
    store i64 %t226, ptr %t224, align 8
    %t228 = icmp sle i64 %t226, 0
    %t227 = zext i1 %t228 to i32
    %t229 = icmp ne i32 %t227, 0
    br i1 %t229, label %str_free84, label %str_free_skip85
str_free84:
    call void @nox_str_free_now(i64 %rt, i64 %t213)
    br label %str_free_done86
str_free_skip85:
    br label %str_free_done86
str_free_done86:
    br label %release_done83
release_skip82:
    br label %release_done83
release_done83:
    %t230 = sub i64 %rt, 48
    %t232 = inttoptr i64 %t230 to ptr
    %t233 = load i8, ptr %t232, !tbaa !8
    %t231 = zext i8 %t233 to i32
    %t234 = sub i64 %rt, 64
    %t236 = inttoptr i64 %t234 to ptr
    %t235 = load i64, ptr %t236, !tbaa !8
    %t237 = icmp ne i32 %t231, 0
    br i1 %t237, label %exc_slow88, label %exc_fast89
exc_fast89:
    %t239 = icmp ne i64 %t235, 0
    %t238 = zext i1 %t239 to i32
    br label %exc_done90
exc_slow88:
    %t240 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done90
exc_done90:
    %t241 = phi i32 [ %t238, %exc_fast89 ], [ %t240, %exc_slow88 ]
    %t242 = icmp ne i32 %t241, 0
    br i1 %t242, label %exc_propagate91, label %exc_continue92
exc_propagate91:
    %t243 = load i64, ptr %t3
    %t245 = icmp eq i64 %t243, 0
    %t244 = zext i1 %t245 to i32
    %t246 = icmp ne i32 %t244, 0
    br i1 %t246, label %release_skip94, label %release93
release93:
    call void @nox_build_Module_release(i64 %rt, i64 %t243)
    br label %release_done95
release_skip94:
    br label %release_done95
release_done95:
    store i64 0, ptr %t3
    %t247 = load i64, ptr %t5
    %t249 = icmp eq i64 %t247, 0
    %t248 = zext i1 %t249 to i32
    %t250 = icmp ne i32 %t248, 0
    br i1 %t250, label %release_skip97, label %release96
release96:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t247)
    br label %release_done98
release_skip97:
    br label %release_done98
release_done98:
    store i64 0, ptr %t5
    ret void
exc_continue92:
    %t251 = load i64, ptr %t11
    %t252 = add i64 ptrtoint (ptr @str115 to i64), 16
    %t253 = load i64, ptr %t11
    %t254 = add i64 %t253, 40
    %t256 = inttoptr i64 %t254 to ptr
    %t255 = load i64, ptr %t256
    %t257 = load i64, ptr %t15
    %t258 = call i64 @nox_int_to_str(i64 %rt, i64 %t257)
    call void @nox_build_Build_edge(i64 %rt, i64 %t251, i64 %t252, i64 %t255, i64 %t258)
    %t260 = icmp eq i64 %t258, 0
    %t259 = zext i1 %t260 to i32
    %t261 = icmp ne i32 %t259, 0
    br i1 %t261, label %release_skip100, label %release99
release99:
    %t262 = sub i64 %t258, 16
    %t264 = inttoptr i64 %t262 to ptr
    %t263 = load atomic i64, ptr %t264 monotonic, align 8
    %t266 = icmp sge i64 %t263, 536870912
    %t265 = zext i1 %t266 to i32
    %t267 = icmp ne i32 %t265, 0
    br i1 %t267, label %str_free_done104, label %str_rel_atomic105
str_rel_atomic105:
    %t268 = sub i64 %t258, 16
    %t269 = inttoptr i64 %t268 to ptr
    %t270 = load i64, ptr %t269, align 8
    %t271 = sub i64 %t270, 1
    store i64 %t271, ptr %t269, align 8
    %t273 = icmp sle i64 %t271, 0
    %t272 = zext i1 %t273 to i32
    %t274 = icmp ne i32 %t272, 0
    br i1 %t274, label %str_free102, label %str_free_skip103
str_free102:
    call void @nox_str_free_now(i64 %rt, i64 %t258)
    br label %str_free_done104
str_free_skip103:
    br label %str_free_done104
str_free_done104:
    br label %release_done101
release_skip100:
    br label %release_done101
release_done101:
    %t275 = sub i64 %rt, 48
    %t277 = inttoptr i64 %t275 to ptr
    %t278 = load i8, ptr %t277, !tbaa !8
    %t276 = zext i8 %t278 to i32
    %t279 = sub i64 %rt, 64
    %t281 = inttoptr i64 %t279 to ptr
    %t280 = load i64, ptr %t281, !tbaa !8
    %t282 = icmp ne i32 %t276, 0
    br i1 %t282, label %exc_slow106, label %exc_fast107
exc_fast107:
    %t284 = icmp ne i64 %t280, 0
    %t283 = zext i1 %t284 to i32
    br label %exc_done108
exc_slow106:
    %t285 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done108
exc_done108:
    %t286 = phi i32 [ %t283, %exc_fast107 ], [ %t285, %exc_slow106 ]
    %t287 = icmp ne i32 %t286, 0
    br i1 %t287, label %exc_propagate109, label %exc_continue110
exc_propagate109:
    %t288 = load i64, ptr %t3
    %t290 = icmp eq i64 %t288, 0
    %t289 = zext i1 %t290 to i32
    %t291 = icmp ne i32 %t289, 0
    br i1 %t291, label %release_skip112, label %release111
release111:
    call void @nox_build_Module_release(i64 %rt, i64 %t288)
    br label %release_done113
release_skip112:
    br label %release_done113
release_done113:
    store i64 0, ptr %t3
    %t292 = load i64, ptr %t5
    %t294 = icmp eq i64 %t292, 0
    %t293 = zext i1 %t294 to i32
    %t295 = icmp ne i32 %t293, 0
    br i1 %t295, label %release_skip115, label %release114
release114:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t292)
    br label %release_done116
release_skip115:
    br label %release_done116
release_done116:
    store i64 0, ptr %t5
    ret void
exc_continue110:
    br label %inline_done66
inline_done66:
    %t296 = load i64, ptr %t3
    %t298 = icmp eq i64 %t296, 0
    %t297 = zext i1 %t298 to i32
    %t299 = icmp ne i32 %t297, 0
    br i1 %t299, label %release_skip118, label %release117
release117:
    call void @nox_build_Module_release(i64 %rt, i64 %t296)
    br label %release_done119
release_skip118:
    br label %release_done119
release_done119:
    store i64 0, ptr %t3
    %t300 = load i64, ptr %t5
    %t302 = icmp eq i64 %t300, 0
    %t301 = zext i1 %t302 to i32
    %t303 = icmp ne i32 %t301, 0
    br i1 %t303, label %release_skip121, label %release120
release120:
    call void @nox_build_Artifact_release(i64 %rt, i64 %t300)
    br label %release_done122
release_skip121:
    br label %release_done122
release_done122:
    store i64 0, ptr %t5
    br label %fn_end123
fn_end123:
    ret void
}
define i32 @main(i32 %argc, i64 %argv) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    %t10 = alloca [8 x i8], align 8
    %rt = call i64 @nox_runtime_init()
    call void @nox_os_init(i32 %argc, i64 %argv)
    call void @nox_register_dispatch_table(i64 ptrtoint (ptr @nox_trace_dispatch to i64), i64 ptrtoint (ptr @nox_gc_free_dispatch to i64), i64 ptrtoint (ptr @nox_class_release_dispatch to i64), i64 ptrtoint (ptr @nox_class_name_dispatch to i64), i64 ptrtoint (ptr @nox_json_make_json_value to i64))
    call void @nox_globals_alloc(i64 %rt)
    store i64 0, ptr %t1
    store i64 0, ptr %t3
    %t4 = call i64 @nox_globals_get(i64 %rt)
    %t5 = add i64 ptrtoint (ptr @str116 to i64), 16
    %t6 = add i64 %t4, 0
    %t7 = inttoptr i64 %t6 to ptr
    store i64 %t5, ptr %t7
    %t11 = sub i64 %rt, 24
    %t13 = inttoptr i64 %t11 to ptr
    %t12 = load i64, ptr %t13
    %t15 = icmp eq i64 %t12, 0
    %t14 = zext i1 %t15 to i32
    %t16 = icmp ne i32 %t14, 0
    br i1 %t16, label %calloc_slow0, label %calloc_chk1
calloc_chk1:
    %t17 = sub i64 %rt, 32
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19
    %t20 = add i64 %t18, 24
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t24 = icmp ne i64 %t21, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %calloc_pop2, label %calloc_slow0
calloc_pop2:
    %t27 = inttoptr i64 %t21 to ptr
    %t26 = load i64, ptr %t27
    %t28 = inttoptr i64 %t20 to ptr
    store i64 %t26, ptr %t28
    %t29 = inttoptr i64 %t21 to ptr
    store i64 1, ptr %t29
    %t30 = add i64 %t21, 8
    store i64 %t30, ptr %t10
    br label %calloc_done3
calloc_slow0:
    %t31 = call i64 @nox_rc_alloc(i64 %rt, i64 80)
    store i64 %t31, ptr %t10
    br label %calloc_done3
calloc_done3:
    %t32 = load i64, ptr %t10
    %t33 = inttoptr i64 %t32 to ptr
    store i64 7, ptr %t33
    %t34 = add i64 %t32, 8
    %t35 = inttoptr i64 %t34 to ptr
    store i64 0, ptr %t35
    %t36 = add i64 %t32, 16
    %t37 = inttoptr i64 %t36 to ptr
    store i64 0, ptr %t37
    %t38 = add i64 %t32, 24
    %t39 = inttoptr i64 %t38 to ptr
    store i64 0, ptr %t39
    %t40 = add i64 %t32, 32
    %t41 = inttoptr i64 %t40 to ptr
    store i64 0, ptr %t41
    %t42 = add i64 %t32, 40
    %t43 = inttoptr i64 %t42 to ptr
    store i64 0, ptr %t43
    %t44 = add i64 %t32, 48
    %t45 = inttoptr i64 %t44 to ptr
    store i64 0, ptr %t45
    %t46 = add i64 %t32, 56
    %t47 = inttoptr i64 %t46 to ptr
    store i64 0, ptr %t47
    %t48 = add i64 %t32, 64
    %t49 = inttoptr i64 %t48 to ptr
    store i64 0, ptr %t49
    %t50 = add i64 %t32, 72
    %t51 = inttoptr i64 %t50 to ptr
    store i64 0, ptr %t51
    call void @nox_build_Build___init__(i64 %rt, i64 %t32)
    %t52 = call i32 @nox_exception_pending(i64 %rt)
    %t53 = icmp ne i32 %t52, 0
    br i1 %t53, label %ctor_init_failed4, label %ctor_init_cont5
ctor_init_failed4:
    %t55 = icmp eq i64 %t32, 0
    %t54 = zext i1 %t55 to i32
    %t56 = icmp ne i32 %t54, 0
    br i1 %t56, label %release_skip7, label %release6
release6:
    call void @nox_build_Build_release(i64 %rt, i64 %t32)
    br label %release_done8
release_skip7:
    br label %release_done8
release_done8:
    br label %ctor_init_cont5
ctor_init_cont5:
    %t57 = sub i64 %rt, 48
    %t59 = inttoptr i64 %t57 to ptr
    %t60 = load i8, ptr %t59, !tbaa !8
    %t58 = zext i8 %t60 to i32
    %t61 = sub i64 %rt, 64
    %t63 = inttoptr i64 %t61 to ptr
    %t62 = load i64, ptr %t63, !tbaa !8
    %t64 = icmp ne i32 %t58, 0
    br i1 %t64, label %exc_slow9, label %exc_fast10
exc_fast10:
    %t66 = icmp ne i64 %t62, 0
    %t65 = zext i1 %t66 to i32
    br label %exc_done11
exc_slow9:
    %t67 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done11
exc_done11:
    %t68 = phi i32 [ %t65, %exc_fast10 ], [ %t67, %exc_slow9 ]
    %t69 = icmp ne i32 %t68, 0
    br i1 %t69, label %exc_propagate12, label %exc_continue13
exc_propagate12:
    call void @nox_unhandled_exception(i64 %rt)
    ret i32 0
exc_continue13:
    %t70 = load i64, ptr %t1
    %t72 = icmp eq i64 %t70, 0
    %t71 = zext i1 %t72 to i32
    %t73 = icmp ne i32 %t71, 0
    br i1 %t73, label %release_skip15, label %release14
release14:
    call void @nox_build_Build_release(i64 %rt, i64 %t70)
    br label %release_done16
release_skip15:
    br label %release_done16
release_done16:
    store i64 0, ptr %t1
    store i64 %t32, ptr %t1
    %t74 = load i64, ptr %t1
    call void @build(i64 %rt, i64 %t74)
    %t75 = sub i64 %rt, 48
    %t77 = inttoptr i64 %t75 to ptr
    %t78 = load i8, ptr %t77, !tbaa !8
    %t76 = zext i8 %t78 to i32
    %t79 = sub i64 %rt, 64
    %t81 = inttoptr i64 %t79 to ptr
    %t80 = load i64, ptr %t81, !tbaa !8
    %t82 = icmp ne i32 %t76, 0
    br i1 %t82, label %exc_slow20, label %exc_fast21
exc_fast21:
    %t84 = icmp ne i64 %t80, 0
    %t83 = zext i1 %t84 to i32
    br label %exc_done22
exc_slow20:
    %t85 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done22
exc_done22:
    %t86 = phi i32 [ %t83, %exc_fast21 ], [ %t85, %exc_slow20 ]
    %t87 = icmp ne i32 %t86, 0
    br i1 %t87, label %exc_propagate23, label %exc_continue24
exc_propagate23:
    br label %try_dispatch17
exc_continue24:
    br label %try_after18
try_dispatch17:
    %t88 = call i64 @nox_exception_take(i64 %rt)
    %t90 = inttoptr i64 %t88 to ptr
    %t89 = load i64, ptr %t90
    br label %except_check25
except_check25:
    %t92 = icmp eq i64 %t89, 8
    %t91 = zext i1 %t92 to i32
    %t93 = icmp ne i32 %t91, 0
    br i1 %t93, label %except_body26, label %except_reraise27
except_body26:
    %t94 = load i64, ptr %t3
    %t96 = icmp eq i64 %t94, 0
    %t95 = zext i1 %t96 to i32
    %t97 = icmp ne i32 %t95, 0
    br i1 %t97, label %release_skip29, label %release28
release28:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t94)
    br label %release_done30
release_skip29:
    br label %release_done30
release_done30:
    store i64 0, ptr %t3
    store i64 %t88, ptr %t3
    %t98 = load i64, ptr %t3
    %t99 = add i64 %t98, 16
    %t101 = inttoptr i64 %t99 to ptr
    %t100 = load i64, ptr %t101
    call void @nox_build__fail(i64 %rt, i64 %t100)
    %t102 = sub i64 %rt, 48
    %t104 = inttoptr i64 %t102 to ptr
    %t105 = load i8, ptr %t104, !tbaa !8
    %t103 = zext i8 %t105 to i32
    %t106 = sub i64 %rt, 64
    %t108 = inttoptr i64 %t106 to ptr
    %t107 = load i64, ptr %t108, !tbaa !8
    %t109 = icmp ne i32 %t103, 0
    br i1 %t109, label %exc_slow31, label %exc_fast32
exc_fast32:
    %t111 = icmp ne i64 %t107, 0
    %t110 = zext i1 %t111 to i32
    br label %exc_done33
exc_slow31:
    %t112 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done33
exc_done33:
    %t113 = phi i32 [ %t110, %exc_fast32 ], [ %t112, %exc_slow31 ]
    %t114 = icmp ne i32 %t113, 0
    br i1 %t114, label %exc_propagate34, label %exc_continue35
exc_propagate34:
    call void @nox_unhandled_exception(i64 %rt)
    ret i32 0
exc_continue35:
    br label %try_after18
except_reraise27:
    call void @nox_raise(i64 %rt, i64 %t88, i64 17)
    %t115 = sub i64 %rt, 48
    %t117 = inttoptr i64 %t115 to ptr
    %t118 = load i8, ptr %t117, !tbaa !8
    %t116 = zext i8 %t118 to i32
    %t119 = sub i64 %rt, 64
    %t121 = inttoptr i64 %t119 to ptr
    %t120 = load i64, ptr %t121, !tbaa !8
    %t122 = icmp ne i32 %t116, 0
    br i1 %t122, label %exc_slow36, label %exc_fast37
exc_fast37:
    %t124 = icmp ne i64 %t120, 0
    %t123 = zext i1 %t124 to i32
    br label %exc_done38
exc_slow36:
    %t125 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done38
exc_done38:
    %t126 = phi i32 [ %t123, %exc_fast37 ], [ %t125, %exc_slow36 ]
    %t127 = icmp ne i32 %t126, 0
    br i1 %t127, label %exc_propagate39, label %exc_continue40
exc_propagate39:
    call void @nox_unhandled_exception(i64 %rt)
    ret i32 0
exc_continue40:
    br label %try_after18
try_after18:
    br label %try_end19
try_end19:
    %t128 = load i64, ptr %t1
    call void @nox_build__finish(i64 %rt, i64 %t128)
    %t129 = sub i64 %rt, 48
    %t131 = inttoptr i64 %t129 to ptr
    %t132 = load i8, ptr %t131, !tbaa !8
    %t130 = zext i8 %t132 to i32
    %t133 = sub i64 %rt, 64
    %t135 = inttoptr i64 %t133 to ptr
    %t134 = load i64, ptr %t135, !tbaa !8
    %t136 = icmp ne i32 %t130, 0
    br i1 %t136, label %exc_slow41, label %exc_fast42
exc_fast42:
    %t138 = icmp ne i64 %t134, 0
    %t137 = zext i1 %t138 to i32
    br label %exc_done43
exc_slow41:
    %t139 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done43
exc_done43:
    %t140 = phi i32 [ %t137, %exc_fast42 ], [ %t139, %exc_slow41 ]
    %t141 = icmp ne i32 %t140, 0
    br i1 %t141, label %exc_propagate44, label %exc_continue45
exc_propagate44:
    call void @nox_unhandled_exception(i64 %rt)
    ret i32 0
exc_continue45:
    %t142 = load i64, ptr %t1
    %t144 = icmp eq i64 %t142, 0
    %t143 = zext i1 %t144 to i32
    %t145 = icmp ne i32 %t143, 0
    br i1 %t145, label %release_skip47, label %release46
release46:
    call void @nox_build_Build_release(i64 %rt, i64 %t142)
    br label %release_done48
release_skip47:
    br label %release_done48
release_done48:
    store i64 0, ptr %t1
    %t146 = load i64, ptr %t3
    %t148 = icmp eq i64 %t146, 0
    %t147 = zext i1 %t148 to i32
    %t149 = icmp ne i32 %t147, 0
    br i1 %t149, label %release_skip50, label %release49
release49:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t146)
    br label %release_done51
release_skip50:
    br label %release_done51
release_done51:
    store i64 0, ptr %t3
    call void @nox_deinit_globals(i64 %rt)
    call void @nox_runtime_deinit(i64 %rt)
    br label %fn_end52
fn_end52:
    ret i32 0
}
define void @List_str_release(i64 %rt, i64 %p) nounwind {
start:
    %t11 = alloca [8 x i8], align 8
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %list_release_free0, label %list_release_done1
list_release_free0:
    %t9 = inttoptr i64 %p to ptr
    %t8 = load i64, ptr %t9
    store i64 0, ptr %t11
    br label %list_release_cond2
list_release_cond2:
    %t12 = load i64, ptr %t11
    %t14 = icmp slt i64 %t12, %t8
    %t13 = zext i1 %t14 to i32
    %t15 = icmp ne i32 %t13, 0
    br i1 %t15, label %list_release_body3, label %list_release_loopend4
list_release_body3:
    %t16 = mul i64 %t12, 8
    %t17 = add i64 %p, 16
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19, !tbaa !6
    %t20 = add i64 %t18, %t16
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t24 = icmp eq i64 %t21, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %list_release_skip5, label %list_release_elem6
list_release_elem6:
    call void @nox_str_release(i64 %rt, i64 %t21)
    br label %list_release_skip5
list_release_skip5:
    %t26 = add i64 %t12, 1
    store i64 %t26, ptr %t11
    br label %list_release_cond2
list_release_loopend4:
    call void @nox_list_free_payload(i64 %rt, i64 %p, i64 8)
    br label %list_release_done1
list_release_done1:
    ret void
}
define void @List_JsonValue_release(i64 %rt, i64 %p) nounwind {
start:
    %t11 = alloca [8 x i8], align 8
    %t0 = sub i64 %p, 8
    %t1 = inttoptr i64 %t0 to ptr
    %t2 = load i64, ptr %t1, align 8
    %t3 = sub i64 %t2, 1
    store i64 %t3, ptr %t1, align 8
    %t5 = and i64 %t3, 4294967295
    %t6 = icmp eq i64 %t5, 0
    %t4 = zext i1 %t6 to i32
    %t7 = icmp ne i32 %t4, 0
    br i1 %t7, label %list_release_free0, label %list_release_done1
list_release_free0:
    %t9 = inttoptr i64 %p to ptr
    %t8 = load i64, ptr %t9
    store i64 0, ptr %t11
    br label %list_release_cond2
list_release_cond2:
    %t12 = load i64, ptr %t11
    %t14 = icmp slt i64 %t12, %t8
    %t13 = zext i1 %t14 to i32
    %t15 = icmp ne i32 %t13, 0
    br i1 %t15, label %list_release_body3, label %list_release_loopend4
list_release_body3:
    %t16 = mul i64 %t12, 8
    %t17 = add i64 %p, 16
    %t19 = inttoptr i64 %t17 to ptr
    %t18 = load i64, ptr %t19, !tbaa !6
    %t20 = add i64 %t18, %t16
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t24 = icmp eq i64 %t21, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %list_release_skip5, label %list_release_elem6
list_release_elem6:
    call void @nox_rc_release_enqueue_fixed(i64 %rt, i64 %t21, i64 ptrtoint (ptr @JsonValue_release to i64))
    br label %list_release_skip5
list_release_skip5:
    %t26 = add i64 %t12, 1
    store i64 %t26, ptr %t11
    br label %list_release_cond2
list_release_loopend4:
    call void @nox_list_free_payload(i64 %rt, i64 %p, i64 8)
    br label %list_release_done1
list_release_done1:
    ret void
}
define i32 @List_str_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t1 = inttoptr i64 %a to ptr
    %t0 = load i64, ptr %t1
    %t3 = inttoptr i64 %b to ptr
    %t2 = load i64, ptr %t3
    %t5 = icmp ne i64 %t0, %t2
    %t4 = zext i1 %t5 to i32
    %t6 = icmp ne i32 %t4, 0
    br i1 %t6, label %listeq_lendiff0, label %listeq_init1
listeq_init1:
    br label %listeq_cond2
listeq_cond2:
    %t7 = phi i64 [ 0, %listeq_init1 ], [ %t8, %listeq_backedge5 ]
    %t10 = icmp slt i64 %t7, %t0
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %listeq_body3, label %listeq_true4
listeq_body3:
    %t12 = mul i64 %t7, 8
    %t13 = add i64 %a, 16
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load i64, ptr %t15, !tbaa !6
    %t16 = add i64 %b, 16
    %t18 = inttoptr i64 %t16 to ptr
    %t17 = load i64, ptr %t18, !tbaa !6
    %t19 = add i64 %t14, %t12
    %t20 = add i64 %t17, %t12
    %t22 = inttoptr i64 %t19 to ptr
    %t21 = load i64, ptr %t22, !tbaa !2
    %t24 = inttoptr i64 %t20 to ptr
    %t23 = load i64, ptr %t24, !tbaa !2
    %t26 = icmp eq i64 %t21, 0
    %t25 = zext i1 %t26 to i32
    %t28 = icmp eq i64 %t23, 0
    %t27 = zext i1 %t28 to i32
    %t29 = or i32 %t25, %t27
    %t30 = icmp ne i32 %t29, 0
    br i1 %t30, label %eqcmp_nullcase6, label %eqcmp_rec7
eqcmp_nullcase6:
    %t31 = and i32 %t25, %t27
    %t32 = icmp ne i32 %t31, 0
    br i1 %t32, label %eqcmp_cont8, label %listeq_lendiff0
eqcmp_rec7:
    %t33 = call i32 @nox_str_eq(i64 %t21, i64 %t23)
    %t34 = icmp ne i32 %t33, 0
    br i1 %t34, label %eqcmp_cont8, label %listeq_lendiff0
eqcmp_cont8:
    br label %listeq_backedge5
listeq_backedge5:
    %t8 = add i64 %t7, 1
    br label %listeq_cond2
listeq_true4:
    ret i32 1
listeq_lendiff0:
    ret i32 0
}
define i32 @List_JsonValue_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t1 = inttoptr i64 %a to ptr
    %t0 = load i64, ptr %t1
    %t3 = inttoptr i64 %b to ptr
    %t2 = load i64, ptr %t3
    %t5 = icmp ne i64 %t0, %t2
    %t4 = zext i1 %t5 to i32
    %t6 = icmp ne i32 %t4, 0
    br i1 %t6, label %listeq_lendiff0, label %listeq_init1
listeq_init1:
    br label %listeq_cond2
listeq_cond2:
    %t7 = phi i64 [ 0, %listeq_init1 ], [ %t8, %listeq_backedge5 ]
    %t10 = icmp slt i64 %t7, %t0
    %t9 = zext i1 %t10 to i32
    %t11 = icmp ne i32 %t9, 0
    br i1 %t11, label %listeq_body3, label %listeq_true4
listeq_body3:
    %t12 = mul i64 %t7, 8
    %t13 = add i64 %a, 16
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load i64, ptr %t15, !tbaa !6
    %t16 = add i64 %b, 16
    %t18 = inttoptr i64 %t16 to ptr
    %t17 = load i64, ptr %t18, !tbaa !6
    %t19 = add i64 %t14, %t12
    %t20 = add i64 %t17, %t12
    %t22 = inttoptr i64 %t19 to ptr
    %t21 = load i64, ptr %t22, !tbaa !2
    %t24 = inttoptr i64 %t20 to ptr
    %t23 = load i64, ptr %t24, !tbaa !2
    %t26 = icmp eq i64 %t21, 0
    %t25 = zext i1 %t26 to i32
    %t28 = icmp eq i64 %t23, 0
    %t27 = zext i1 %t28 to i32
    %t29 = or i32 %t25, %t27
    %t30 = icmp ne i32 %t29, 0
    br i1 %t30, label %eqcmp_nullcase6, label %eqcmp_rec7
eqcmp_nullcase6:
    %t31 = and i32 %t25, %t27
    %t32 = icmp ne i32 %t31, 0
    br i1 %t32, label %eqcmp_cont8, label %listeq_lendiff0
eqcmp_rec7:
    %t33 = call i32 @JsonValue_eq(i64 %rt, i64 %t21, i64 %t23)
    %t34 = icmp ne i32 %t33, 0
    br i1 %t34, label %eqcmp_cont8, label %listeq_lendiff0
eqcmp_cont8:
    br label %listeq_backedge5
listeq_backedge5:
    %t8 = add i64 %t7, 1
    br label %listeq_cond2
listeq_true4:
    ret i32 1
listeq_lendiff0:
    ret i32 0
}
define i32 @Dict_str_eq(i64 %rt, i64 %a, i64 %b) nounwind {
start:
    %t0 = call i32 @nox_dict_eq(i64 %rt, i64 %a, i64 %b, i32 2, i64 0)
    ret i32 %t0
}
define void @Exception___init___c(i64 %rt, i64 %p_self, i64 %p_message) nounwind {
start:
    %t1 = alloca [8 x i8], align 8
    %t3 = alloca [8 x i8], align 8
    store i64 %p_self, ptr %t1
    store i64 %p_message, ptr %t3
    %t4 = load i64, ptr %t1
    %t5 = load i64, ptr %t3
    store i64 0, ptr %t3
    %t6 = add i64 %t4, 16
    %t8 = inttoptr i64 %t6 to ptr
    %t7 = load i64, ptr %t8
    %t9 = inttoptr i64 %t6 to ptr
    store i64 %t5, ptr %t9
    %t11 = icmp eq i64 %t7, 0
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %release_skip1, label %release0
release0:
    %t13 = sub i64 %t7, 16
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load atomic i64, ptr %t15 monotonic, align 8
    %t17 = icmp sge i64 %t14, 536870912
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %str_free_done5, label %str_rel_atomic6
str_rel_atomic6:
    %t19 = sub i64 %t7, 16
    %t20 = inttoptr i64 %t19 to ptr
    %t21 = load i64, ptr %t20, align 8
    %t22 = sub i64 %t21, 1
    store i64 %t22, ptr %t20, align 8
    %t24 = icmp sle i64 %t22, 0
    %t23 = zext i1 %t24 to i32
    %t25 = icmp ne i32 %t23, 0
    br i1 %t25, label %str_free3, label %str_free_skip4
str_free3:
    call void @nox_str_free_now(i64 %rt, i64 %t7)
    br label %str_free_done5
str_free_skip4:
    br label %str_free_done5
str_free_done5:
    br label %release_done2
release_skip1:
    br label %release_done2
release_done2:
    %t26 = load i64, ptr %t1
    %t27 = add i64 %t26, 24
    %t28 = inttoptr i64 %t27 to ptr
    store i64 0, ptr %t28
    %t29 = load i64, ptr %t1
    %t30 = add i64 ptrtoint (ptr @str117 to i64), 16
    %t31 = add i64 %t29, 32
    %t33 = inttoptr i64 %t31 to ptr
    %t32 = load i64, ptr %t33
    %t34 = inttoptr i64 %t31 to ptr
    store i64 %t30, ptr %t34
    %t36 = icmp eq i64 %t32, 0
    %t35 = zext i1 %t36 to i32
    %t37 = icmp ne i32 %t35, 0
    br i1 %t37, label %release_skip8, label %release7
release7:
    %t38 = sub i64 %t32, 16
    %t40 = inttoptr i64 %t38 to ptr
    %t39 = load atomic i64, ptr %t40 monotonic, align 8
    %t42 = icmp sge i64 %t39, 536870912
    %t41 = zext i1 %t42 to i32
    %t43 = icmp ne i32 %t41, 0
    br i1 %t43, label %str_free_done12, label %str_rel_atomic13
str_rel_atomic13:
    %t44 = sub i64 %t32, 16
    %t45 = inttoptr i64 %t44 to ptr
    %t46 = load i64, ptr %t45, align 8
    %t47 = sub i64 %t46, 1
    store i64 %t47, ptr %t45, align 8
    %t49 = icmp sle i64 %t47, 0
    %t48 = zext i1 %t49 to i32
    %t50 = icmp ne i32 %t48, 0
    br i1 %t50, label %str_free10, label %str_free_skip11
str_free10:
    call void @nox_str_free_now(i64 %rt, i64 %t32)
    br label %str_free_done12
str_free_skip11:
    br label %str_free_done12
str_free_done12:
    br label %release_done9
release_skip8:
    br label %release_done9
release_done9:
    br label %fn_end14
fn_end14:
    ret void
}
@__nox_decorators = private unnamed_addr constant [1 x i64] [i64 0]
@__nox_decorator_args = private unnamed_addr constant [1 x i64] [i64 0]
@__nox_decorator_arg_kinds = private unnamed_addr constant [1 x i64] [i64 0]
@__nox_decorator_list_items = private unnamed_addr constant [1 x i64] [i64 0]
define i64 @__nox_reflect_decorator_count(i64 %rt) nounwind {
start:
    ret i64 0
}
define i64 @__nox_reflect_decorator_target_name(i64 %rt, i64 %i) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 0
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    ret i64 %t3
}
define i64 @__nox_reflect_decorator_name(i64 %rt, i64 %i) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 8
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    ret i64 %t3
}
define i64 @__nox_reflect_decorator_arg_count(i64 %rt, i64 %i) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 16
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    ret i64 %t3
}
define i64 @__nox_reflect_decorator_arg(i64 %rt, i64 %i, i64 %j) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 24
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t3, %j
    %t6 = mul i64 %t5, 8
    %t7 = add i64 ptrtoint (ptr @__nox_decorator_arg_kinds to i64), %t6
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    %t11 = icmp eq i64 %t8, 0
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %dec_arg_is_string0, label %dec_arg_not_string1
dec_arg_not_string1:
    %t13 = add i64 ptrtoint (ptr @str118 to i64), 16
    ret i64 %t13
dec_arg_is_string0:
    %t14 = mul i64 %i, 40
    %t15 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t14
    %t16 = add i64 %t15, 24
    %t18 = inttoptr i64 %t16 to ptr
    %t17 = load i64, ptr %t18
    %t19 = add i64 %t17, %j
    %t20 = mul i64 %t19, 8
    %t21 = add i64 ptrtoint (ptr @__nox_decorator_args to i64), %t20
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load i64, ptr %t23
    ret i64 %t22
}
define i64 @__nox_reflect_decorator_arg_kind(i64 %rt, i64 %i, i64 %j) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 24
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t3, %j
    %t6 = mul i64 %t5, 8
    %t7 = add i64 ptrtoint (ptr @__nox_decorator_arg_kinds to i64), %t6
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    ret i64 %t8
}
define i64 @__nox_reflect_decorator_arg_int(i64 %rt, i64 %i, i64 %j) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 24
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t3, %j
    %t6 = mul i64 %t5, 8
    %t7 = add i64 ptrtoint (ptr @__nox_decorator_arg_kinds to i64), %t6
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    %t11 = icmp eq i64 %t8, 1
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %dec_arg_is_int0, label %dec_arg_not_int1
dec_arg_not_int1:
    ret i64 0
dec_arg_is_int0:
    %t13 = mul i64 %i, 40
    %t14 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t13
    %t15 = add i64 %t14, 24
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t18 = add i64 %t16, %j
    %t19 = mul i64 %t18, 8
    %t20 = add i64 ptrtoint (ptr @__nox_decorator_args to i64), %t19
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    ret i64 %t21
}
define i32 @__nox_reflect_decorator_arg_bool(i64 %rt, i64 %i, i64 %j) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 24
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t3, %j
    %t6 = mul i64 %t5, 8
    %t7 = add i64 ptrtoint (ptr @__nox_decorator_arg_kinds to i64), %t6
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    %t11 = icmp eq i64 %t8, 2
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %dec_arg_is_bool0, label %dec_arg_not_bool1
dec_arg_not_bool1:
    ret i32 0
dec_arg_is_bool0:
    %t13 = mul i64 %i, 40
    %t14 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t13
    %t15 = add i64 %t14, 24
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t18 = add i64 %t16, %j
    %t19 = mul i64 %t18, 8
    %t20 = add i64 ptrtoint (ptr @__nox_decorator_args to i64), %t19
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t23 = trunc i64 %t21 to i32
    ret i32 %t23
}
define i64 @__nox_reflect_decorator_arg_list_len(i64 %rt, i64 %i, i64 %j) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 24
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t3, %j
    %t6 = mul i64 %t5, 8
    %t7 = add i64 ptrtoint (ptr @__nox_decorator_arg_kinds to i64), %t6
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    %t11 = icmp eq i64 %t8, 3
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %dec_arg_is_list0, label %dec_arg_not_list1
dec_arg_not_list1:
    ret i64 0
dec_arg_is_list0:
    %t13 = mul i64 %i, 40
    %t14 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t13
    %t15 = add i64 %t14, 24
    %t17 = inttoptr i64 %t15 to ptr
    %t16 = load i64, ptr %t17
    %t18 = add i64 %t16, %j
    %t19 = mul i64 %t18, 8
    %t20 = add i64 ptrtoint (ptr @__nox_decorator_args to i64), %t19
    %t22 = inttoptr i64 %t20 to ptr
    %t21 = load i64, ptr %t22
    %t23 = and i64 %t21, 4294967295
    ret i64 %t23
}
define i64 @__nox_reflect_decorator_arg_list_item(i64 %rt, i64 %i, i64 %j, i64 %k) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 24
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = add i64 %t3, %j
    %t6 = mul i64 %t5, 8
    %t7 = add i64 ptrtoint (ptr @__nox_decorator_arg_kinds to i64), %t6
    %t9 = inttoptr i64 %t7 to ptr
    %t8 = load i64, ptr %t9
    %t11 = icmp eq i64 %t8, 3
    %t10 = zext i1 %t11 to i32
    %t12 = icmp ne i32 %t10, 0
    br i1 %t12, label %dec_arg_list_item_match0, label %dec_arg_list_item_mismatch1
dec_arg_list_item_mismatch1:
    %t13 = add i64 ptrtoint (ptr @str119 to i64), 16
    ret i64 %t13
dec_arg_list_item_match0:
    %t14 = mul i64 %i, 40
    %t15 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t14
    %t16 = add i64 %t15, 24
    %t18 = inttoptr i64 %t16 to ptr
    %t17 = load i64, ptr %t18
    %t19 = add i64 %t17, %j
    %t20 = mul i64 %t19, 8
    %t21 = add i64 ptrtoint (ptr @__nox_decorator_args to i64), %t20
    %t23 = inttoptr i64 %t21 to ptr
    %t22 = load i64, ptr %t23
    %t24 = and i64 %t22, 4294967295
    %t26 = icmp ult i64 %k, %t24
    %t25 = zext i1 %t26 to i32
    %t27 = icmp ne i32 %t25, 0
    br i1 %t27, label %dec_arg_list_item_bounds_ok2, label %dec_arg_list_item_bounds_bad3
dec_arg_list_item_bounds_bad3:
    %t28 = add i64 ptrtoint (ptr @str120 to i64), 16
    ret i64 %t28
dec_arg_list_item_bounds_ok2:
    %t29 = lshr i64 %t22, 32
    %t30 = add i64 %t29, %k
    %t31 = mul i64 %t30, 8
    %t32 = add i64 ptrtoint (ptr @__nox_decorator_list_items to i64), %t31
    %t34 = inttoptr i64 %t32 to ptr
    %t33 = load i64, ptr %t34
    ret i64 %t33
}
define i32 @__nox_reflect_decorator_is_handler(i64 %rt, i64 %i) nounwind {
start:
    %t0 = mul i64 %i, 40
    %t1 = add i64 ptrtoint (ptr @__nox_decorators to i64), %t0
    %t2 = add i64 %t1, 32
    %t4 = inttoptr i64 %t2 to ptr
    %t3 = load i64, ptr %t4
    %t5 = trunc i64 %t3 to i32
    ret i32 %t5
}
define i64 @__nox_reflect_decorator_handler(i64 %rt, i64 %i) nounwind {
start:
    ret i64 0
}
define internal void @__nox_braise_0(i64 %rt, i64 %line) nounwind noinline cold {
start:
    %t3 = alloca [8 x i8], align 8
    %t0 = add i64 ptrtoint (ptr @str121 to i64), 16
    %t4 = sub i64 %rt, 24
    %t6 = inttoptr i64 %t4 to ptr
    %t5 = load i64, ptr %t6
    %t8 = icmp eq i64 %t5, 0
    %t7 = zext i1 %t8 to i32
    %t9 = icmp ne i32 %t7, 0
    br i1 %t9, label %calloc_slow0, label %calloc_chk1
calloc_chk1:
    %t10 = sub i64 %rt, 32
    %t12 = inttoptr i64 %t10 to ptr
    %t11 = load i64, ptr %t12
    %t13 = add i64 %t11, 16
    %t15 = inttoptr i64 %t13 to ptr
    %t14 = load i64, ptr %t15
    %t17 = icmp ne i64 %t14, 0
    %t16 = zext i1 %t17 to i32
    %t18 = icmp ne i32 %t16, 0
    br i1 %t18, label %calloc_pop2, label %calloc_slow0
calloc_pop2:
    %t20 = inttoptr i64 %t14 to ptr
    %t19 = load i64, ptr %t20
    %t21 = inttoptr i64 %t13 to ptr
    store i64 %t19, ptr %t21
    %t22 = inttoptr i64 %t14 to ptr
    store i64 1, ptr %t22
    %t23 = add i64 %t14, 8
    store i64 %t23, ptr %t3
    br label %calloc_done3
calloc_slow0:
    %t24 = call i64 @nox_rc_alloc(i64 %rt, i64 40)
    store i64 %t24, ptr %t3
    br label %calloc_done3
calloc_done3:
    %t25 = load i64, ptr %t3
    %t26 = inttoptr i64 %t25 to ptr
    store i64 14, ptr %t26
    %t27 = add i64 %t25, 8
    %t28 = inttoptr i64 %t27 to ptr
    store i64 ptrtoint (ptr @KeyError_vtable to i64), ptr %t28
    %t29 = add i64 %t25, 16
    %t30 = inttoptr i64 %t29 to ptr
    store i64 0, ptr %t30
    %t31 = add i64 %t25, 24
    %t32 = inttoptr i64 %t31 to ptr
    store i64 0, ptr %t32
    %t33 = add i64 %t25, 32
    %t34 = inttoptr i64 %t33 to ptr
    store i64 0, ptr %t34
    call void @Exception___init__(i64 %rt, i64 %t25, i64 %t0)
    %t35 = call i32 @nox_exception_pending(i64 %rt)
    %t36 = icmp ne i32 %t35, 0
    br i1 %t36, label %ctor_init_failed4, label %ctor_init_cont5
ctor_init_failed4:
    %t38 = icmp eq i64 %t25, 0
    %t37 = zext i1 %t38 to i32
    %t39 = icmp ne i32 %t37, 0
    br i1 %t39, label %release_skip7, label %release6
release6:
    call void @nox_rc_release_enqueue_dynamic(i64 %rt, i64 %t25)
    br label %release_done8
release_skip7:
    br label %release_done8
release_done8:
    br label %ctor_init_cont5
ctor_init_cont5:
    %t40 = sub i64 %rt, 48
    %t42 = inttoptr i64 %t40 to ptr
    %t43 = load i8, ptr %t42, !tbaa !8
    %t41 = zext i8 %t43 to i32
    %t44 = sub i64 %rt, 64
    %t46 = inttoptr i64 %t44 to ptr
    %t45 = load i64, ptr %t46, !tbaa !8
    %t47 = icmp ne i32 %t41, 0
    br i1 %t47, label %exc_slow9, label %exc_fast10
exc_fast10:
    %t49 = icmp ne i64 %t45, 0
    %t48 = zext i1 %t49 to i32
    br label %exc_done11
exc_slow9:
    %t50 = call i32 @nox_exception_pending(i64 %rt)
    br label %exc_done11
exc_done11:
    %t51 = phi i32 [ %t48, %exc_fast10 ], [ %t50, %exc_slow9 ]
    %t52 = icmp ne i32 %t51, 0
    br i1 %t52, label %exc_propagate12, label %exc_continue13
exc_propagate12:
    ret void
exc_continue13:
    %t53 = add i64 %t25, 24
    %t54 = inttoptr i64 %t53 to ptr
    store i64 %line, ptr %t54
    call void @nox_raise(i64 %rt, i64 %t25, i64 %line)
    ret void
}
@str0 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str1 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str2 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str3 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str4 = private unnamed_addr global { i64, i64, [12 x i8] } { i64 1073741824, i64 2305843009213693963, [12 x i8] c"--nox-host=\00" }
@str5 = private unnamed_addr global { i64, i64, [11 x i8] } { i64 1073741824, i64 2305843009213693962, [11 x i8] c"--nox-abi=\00" }
@str6 = private unnamed_addr global { i64, i64, [23 x i8] } { i64 1073741824, i64 2305843009213693974, [23 x i8] c"--nox-package-version=\00" }
@str7 = private unnamed_addr global { i64, i64, [3 x i8] } { i64 1073741824, i64 2305843009213693954, [3 x i8] c"-D\00" }
@str8 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"=\00" }
@str9 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"true\00" }
@str10 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"step\00" }
@str11 = private unnamed_addr global { i64, i64, [8 x i8] } { i64 1073741824, i64 2305843009213693959, [8 x i8] c"install\00" }
@str12 = private unnamed_addr global { i64, i64, [68 x i8] } { i64 1073741824, i64 2305843009213694019, [68 x i8] c"build and install every artifact passed to b.install (default step)\00" }
@str13 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"step\00" }
@str14 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"test\00" }
@str15 = private unnamed_addr global { i64, i64, [36 x i8] } { i64 1073741824, i64 2305843009213693987, [36 x i8] c"run every test declared with b.test\00" }
@str16 = private unnamed_addr global { i64, i64, [6 x i8] } { i64 1073741824, i64 2305843009213693957, [6 x i8] c"node\09\00" }
@str17 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\09\00" }
@str18 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\09\00" }
@str19 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\09\00" }
@str20 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\09\00" }
@str21 = private unnamed_addr global { i64, i64, [15 x i8] } { i64 1073741824, i64 2305843009213693966, [15 x i8] c"build option '\00" }
@str22 = private unnamed_addr global { i64, i64, [20 x i8] } { i64 1073741824, i64 2305843009213693971, [20 x i8] c"' is declared twice\00" }
@str23 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"opt\09\00" }
@str24 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\09\00" }
@str25 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\09\00" }
@str26 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\09\00" }
@str27 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"true\00" }
@str28 = private unnamed_addr global { i64, i64, [6 x i8] } { i64 1073741824, i64 2305843009213693957, [6 x i8] c"false\00" }
@str29 = private unnamed_addr global { i64, i64, [16 x i8] } { i64 1073741824, i64 2305843009213693967, [16 x i8] c"build option -D\00" }
@str30 = private unnamed_addr global { i64, i64, [30 x i8] } { i64 1073741824, i64 2305843009213693981, [30 x i8] c" expects true or false, got '\00" }
@str31 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"'\00" }
@str32 = private unnamed_addr global { i64, i64, [6 x i8] } { i64 1073741824, i64 2305843009213693957, [6 x i8] c"false\00" }
@str33 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"true\00" }
@str34 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"bool\00" }
@str35 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"str\00" }
@str36 = private unnamed_addr global { i64, i64, [7 x i8] } { i64 1073741824, i64 2305843009213693958, [7 x i8] c"target\00" }
@str37 = private unnamed_addr global { i64, i64, [61 x i8] } { i64 1073741824, i64 2305843009213694012, [61 x i8] c"compilation target (noxc build --target values; empty: host)\00" }
@str38 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str39 = private unnamed_addr global { i64, i64, [9 x i8] } { i64 1073741824, i64 2305843009213693960, [9 x i8] c"optimize\00" }
@str40 = private unnamed_addr global { i64, i64, [46 x i8] } { i64 1073741824, i64 2305843009213693997, [46 x i8] c"optimization mode: release (default) or debug\00" }
@str41 = private unnamed_addr global { i64, i64, [8 x i8] } { i64 1073741824, i64 2305843009213693959, [8 x i8] c"release\00" }
@str42 = private unnamed_addr global { i64, i64, [8 x i8] } { i64 1073741824, i64 2305843009213693959, [8 x i8] c"release\00" }
@str43 = private unnamed_addr global { i64, i64, [6 x i8] } { i64 1073741824, i64 2305843009213693957, [6 x i8] c"debug\00" }
@str44 = private unnamed_addr global { i64, i64, [56 x i8] } { i64 1073741824, i64 2305843009213694007, [56 x i8] c"build option -Doptimize expects release or debug, got '\00" }
@str45 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"'\00" }
@str46 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"mod\00" }
@str47 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"exe\00" }
@str48 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"lib\00" }
@str49 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"obj\00" }
@str50 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"csrc\00" }
@str51 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"flag\00" }
@str52 = private unnamed_addr global { i64, i64, [8 x i8] } { i64 1073741824, i64 2305843009213693959, [8 x i8] c"install\00" }
@str53 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str54 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str55 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"test\00" }
@str56 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str57 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"run\00" }
@str58 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str59 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"arg\00" }
@str60 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"tool\00" }
@str61 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"arg\00" }
@str62 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"gen\00" }
@str63 = private unnamed_addr global { i64, i64, [16 x i8] } { i64 1073741824, i64 2305843009213693967, [16 x i8] c".nox-build/gen/\00" }
@str64 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"step\00" }
@str65 = private unnamed_addr global { i64, i64, [9 x i8] } { i64 1073741824, i64 2305843009213693960, [9 x i8] c"provide\09\00" }
@str66 = private unnamed_addr global { i64, i64, [13 x i8] } { i64 1073741824, i64 2305843009213693964, [13 x i8] c"provide_sys\09\00" }
@str67 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str68 = private unnamed_addr global { i64, i64, [6 x i8] } { i64 1073741824, i64 2305843009213693957, [6 x i8] c"const\00" }
@str69 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"=\00" }
@str70 = private unnamed_addr global { i64, i64, [7 x i8] } { i64 1073741824, i64 2305843009213693958, [7 x i8] c"target\00" }
@str71 = private unnamed_addr global { i64, i64, [8 x i8] } { i64 1073741824, i64 2305843009213693959, [8 x i8] c"release\00" }
@str72 = private unnamed_addr global { i64, i64, [6 x i8] } { i64 1073741824, i64 2305843009213693957, [6 x i8] c"debug\00" }
@str73 = private unnamed_addr global { i64, i64, [45 x i8] } { i64 1073741824, i64 2305843009213693996, [45 x i8] c"set_optimize expects release or debug, got '\00" }
@str74 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"'\00" }
@str75 = private unnamed_addr global { i64, i64, [9 x i8] } { i64 1073741824, i64 2305843009213693960, [9 x i8] c"optimize\00" }
@str76 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"llvm\00" }
@str77 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"qbe\00" }
@str78 = private unnamed_addr global { i64, i64, [39 x i8] } { i64 1073741824, i64 2305843009213693990, [39 x i8] c"set_backend expects llvm or qbe, got '\00" }
@str79 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"'\00" }
@str80 = private unnamed_addr global { i64, i64, [8 x i8] } { i64 1073741824, i64 2305843009213693959, [8 x i8] c"backend\00" }
@str81 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"link\00" }
@str82 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"sys\00" }
@str83 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str84 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str85 = private unnamed_addr global { i64, i64, [19 x i8] } { i64 1073741824, i64 2305843009213693970, [19 x i8] c"\01nox-build-graph\091\00" }
@str86 = private unnamed_addr global { i64, i64, [27 x i8] } { i64 1073741824, i64 2305843009213693978, [27 x i8] c"invalid format specifier: \00" }
@str87 = private unnamed_addr global { i64, i64, [27 x i8] } { i64 1073741824, i64 2305843009213693978, [27 x i8] c"invalid format specifier: \00" }
@str88 = private unnamed_addr global { i64, i64, [27 x i8] } { i64 1073741824, i64 2305843009213693978, [27 x i8] c"invalid format specifier: \00" }
@str89 = private unnamed_addr global { i64, i64, [31 x i8] } { i64 1073741824, i64 2305843009213693982, [31 x i8] c"ord() cannot take an empty str\00" }
@str90 = private unnamed_addr global { i64, i64, [33 x i8] } { i64 1073741824, i64 2305843009213693984, [33 x i8] c"environment variable not found: \00" }
@str91 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"=\00" }
@str92 = private unnamed_addr global { i64, i64, [23 x i8] } { i64 1073741824, i64 2305843009213693974, [23 x i8] c"cannot write to stdout\00" }
@str93 = private unnamed_addr global { i64, i64, [23 x i8] } { i64 1073741824, i64 2305843009213693974, [23 x i8] c"cannot write to stderr\00" }
@str94 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str95 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\5C\00" }
@str96 = private unnamed_addr global { i64, i64, [3 x i8] } { i64 1073741824, i64 2305843009213693954, [3 x i8] c"\5C\5C\00" }
@str97 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\09\00" }
@str98 = private unnamed_addr global { i64, i64, [3 x i8] } { i64 1073741824, i64 2305843009213693954, [3 x i8] c"\5Ct\00" }
@str99 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\0A\00" }
@str100 = private unnamed_addr global { i64, i64, [3 x i8] } { i64 1073741824, i64 2305843009213693954, [3 x i8] c"\5Cn\00" }
@str101 = private unnamed_addr global { i64, i64, [8 x i8] } { i64 1073741824, i64 2305843009213693959, [8 x i8] c"error: \00" }
@str102 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\0A\00" }
@str103 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\0A\00" }
@str104 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"\0A\00" }
@str105 = private unnamed_addr global { i64, i64, [5 x i8] } { i64 1073741824, i64 2305843009213693956, [5 x i8] c"info\00" }
@str106 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"k\00" }
@str107 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"x\00" }
@str108 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"k\00" }
@str109 = private unnamed_addr global { i64, i64, [2 x i8] } { i64 1073741824, i64 2305843009213693953, [2 x i8] c"y\00" }
@str110 = private unnamed_addr global { i64, i64, [3 x i8] } { i64 1073741824, i64 2305843009213693954, [3 x i8] c"gm\00" }
@str111 = private unnamed_addr global { i64, i64, [9 x i8] } { i64 1073741824, i64 2305843009213693960, [9 x i8] c"main.nox\00" }
@str112 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str113 = private unnamed_addr global { i64, i64, [8 x i8] } { i64 1073741824, i64 2305843009213693959, [8 x i8] c"install\00" }
@str114 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str115 = private unnamed_addr global { i64, i64, [4 x i8] } { i64 1073741824, i64 2305843009213693955, [4 x i8] c"dep\00" }
@str116 = private unnamed_addr global { i64, i64, [19 x i8] } { i64 1073741824, i64 2305843009213693970, [19 x i8] c"\01nox-build-graph\091\00" }
@str117 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str118 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str119 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str120 = private unnamed_addr global { i64, i64, [1 x i8] } { i64 1073741824, i64 2305843009213693952, [1 x i8] c"\00" }
@str121 = private unnamed_addr global { i64, i64, [14 x i8] } { i64 1073741824, i64 2305843009213693965, [14 x i8] c"key not found\00" }
declare void @nox_str_free_now(i64, i64) nounwind
declare void @nox_rc_free_payload(i64, i64, i64) nounwind
declare i32 @nox_str_eq(i64, i64) nounwind
declare i64 @nox_trace_buf_alloc(i64, i64) nounwind
declare void @nox_cycle_possible_root(i64, i64) nounwind
declare void @nox_cycle_forget(i64, i64) nounwind
declare void @nox_list_shallow_gc_free(i64, i64) nounwind
declare i64 @nox_rc_alloc(i64, i64) nounwind
declare i64 @nox_dict_new(i64, i32) nounwind
declare void @nox_dict_release(i64, i64, i32, i32, i32) nounwind
declare i64 @nox_os_arg_count_raw() nounwind
declare i64 @nox_os_arg_raw(i64, i64) nounwind
declare i64 @nox_strings_starts_with_raw(i64, i64) nounwind
declare i64 @nox_str_char_count(i64) nounwind
declare i64 @nox_str_slice_op(i64, i64, i64, i32, i64, i32, i64, i32) nounwind
declare i64 @nox_str_find(i64, i64) nounwind
declare void @nox_dict_set(i64, i64, i32, i32, i32, i64, i64) nounwind
declare i32 @nox_exception_pending(i64) nounwind
declare i64 @nox_str_concat_n(i64, i64, i64) nounwind
declare i64 @nox_str_append(i64, i64, i64) nounwind
declare i64 @nox_list_grow(i64, i64, i64) nounwind
declare void @nox_out_of_memory() nounwind
declare void @nox_rc_release_enqueue_dynamic(i64, i64) nounwind
declare void @nox_raise(i64, i64, i64) nounwind
declare i32 @nox_dict_contains(i64, i64, i32, i64) nounwind
declare i64 @nox_dict_get(i64, i64, i32, i64) nounwind
declare i64 @nox_int_to_str(i64, i64) nounwind
declare i64 @nox_str_concat(i64, i64, i64) nounwind
declare void @nox_rc_release_enqueue_fixed(i64, i64, i64) nounwind
declare i64 @nox_alloc(i64, i64) nounwind
declare void @nox_globals_set(i64, i64) nounwind
declare i64 @nox_globals_get(i64) nounwind
declare void @nox_free(i64, i64, i64) nounwind
declare i64 @nox_stdin_read_line_raw(i64) nounwind
declare double @nox_float_round_digits_raw(double, i64) nounwind
declare i64 @nox_format_spec_check(i64, i64) nounwind
declare i64 @nox_format_int_raw(i64, i64, i64) nounwind
declare i64 @nox_format_float_raw(i64, double, i64) nounwind
declare i64 @nox_format_str_raw(i64, i64, i64) nounwind
declare i64 @nox_chr_raw(i64, i64) nounwind
declare i64 @nox_ord_raw(i64) nounwind
declare i64 @nox_os_has_env(i64) nounwind
declare i64 @nox_os_getenv_raw(i64, i64) nounwind
declare void @nox_os_exit_raw(i64) nounwind
declare void @nox_os_set_var_raw(i64, i64) nounwind
declare i64 @nox_os_current_dir_raw(i64) nounwind
declare i64 @nox_os_environ_raw(i64) nounwind
declare i64 @nox_os_write_fd_raw(i64, i64) nounwind
declare i64 @nox_os_executable_path_raw(i64) nounwind
declare i64 @nox_dict_keys(i64, i64, i32, i64) nounwind
declare i64 @nox_str_is_ascii(i64) nounwind
declare i64 @nox_str_chars(i64, i64) nounwind
declare i64 @nox_runtime_init() nounwind
declare void @nox_os_init(i32, i64) nounwind
declare void @nox_register_dispatch_table(i64, i64, i64, i64, i64) nounwind
declare void @nox_unhandled_exception(i64) nounwind
declare i64 @nox_exception_take(i64) nounwind
declare void @nox_runtime_deinit(i64) nounwind
declare void @nox_str_release(i64, i64) nounwind
declare void @nox_list_free_payload(i64, i64, i64) nounwind
declare i32 @nox_dict_eq(i64, i64, i64, i32, i64) nounwind
!0 = !{!"branch_weights", i32 1, i32 4000}
!1 = !{!3, !3, i64 0}
!2 = !{!4, !4, i64 0}
!3 = !{!"nox.list.len", !5}
!4 = !{!"nox.list.elem", !5}
!5 = !{!"nox.root"}
!6 = !{!7, !7, i64 0}
!7 = !{!"nox.list.data", !5}
!8 = !{!9, !9, i64 0}
!9 = !{!"nox.rt.hot", !5}
