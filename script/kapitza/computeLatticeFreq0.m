function f0 = computeLatticeFreq0(V0)
    atom = getAtom("Lithium7");
    laser = Laser(wavelength = 1064e-9,power = 1);
    ol = OpticalLattice(atom,laser);
    ol.DepthSpec = V0 * ol.RecoilEnergy;
    f0 = ol.HarmonicFrequency;
end