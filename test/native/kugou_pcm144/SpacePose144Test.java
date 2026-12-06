package com.ryanheise.just_audio;

/** Checks sensor-independent policy with wrap crossings and upside-down poses. */
public final class SpacePose144Test {
    private static int passed;
    private static void equal(float expected, float actual) {
        if (Math.abs(expected - actual) > .001) throw new AssertionError(expected + " != " + actual);
        passed++;
    }
    public static void main(String[] args) {
        KugouSpacePose relative = new KugouSpacePose();
        equal(0, relative.update(70, 0, 0));
        equal(10, relative.update(90, 0, 0));
        equal(50, relative.update(120, 0, 0));
        equal(50, relative.update(Float.NaN, 0, 0));
        KugouSpacePose clockwise = new KugouSpacePose();
        equal(0, clockwise.update(350, 0, 0));
        equal(10, clockwise.update(10, 0, 0));
        equal(15, clockwise.update(10, 0, 0));
        KugouSpacePose anticlockwise = new KugouSpacePose();
        equal(0, anticlockwise.update(10, 0, 0));
        equal(350, anticlockwise.update(350, 0, 0));
        KugouSpacePose held = new KugouSpacePose();
        equal(0, held.update(0, 0, 0));
        equal(0, held.update(.9f, 0, 0));
        KugouSpacePose upsideDown = new KugouSpacePose();
        equal(0, upsideDown.update(0, 45, 180));
        equal(90, upsideDown.update(90, 45, 180));
        System.out.println("Space orientation host: " + passed + " checks passed; no Android sensors or native DSP executed.");
    }
}
