# Custom ICs (Mixed mode, desktop)

1. In a Mixed circuit, place **IC pin** parts (parts drawer > Custom ICs) where
   the circuit connects to the outside. Rename each one (its label is the pin
   name). Pins are laid out by position: top to bottom, first half on the left
   of the package, the rest on the right.
2. **File > Save as IC...** names it and writes `<name>.voltic` to
   `<workspace>/ICs` (default `~/VoltSim/ICs`).
3. The IC appears under **Custom ICs** in the parts drawer in every circuit.
4. **File > Edit IC...** opens the IC's circuit in a tab. Edit it and use
   **Save as IC...** with the same name to replace it. Circuits already placed
   keep the old package until reopened.
5. **Import IC / Export IC** share a `.voltic` file with other people.

Inside an IC use an IC pin for ground (ICs can contain other ICs). A ground
symbol inside an IC joins the circuit's ground. ICs are expanded into their
parts when the simulation starts, so every part inside simulates normally
(including microcontrollers and their code).
