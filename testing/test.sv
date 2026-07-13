/* this is a test code that counts and outputs a 4 counter value on pressing a button
 package pin a10- lsb
 h13
 G05
 g06

 keeps counting until it reaches 15 and then resets to 0 and then continues counting again. */


 module counter_test (
    input logic clk,
    input logic reset,
    input logic button,
    output logic [3:0] count
    );

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            count <= 4'b0000; // Reset count to 0
        end else if (button) begin
            if (count == 4'b1111) begin
                count <= 4'b0000; // Reset to 0 after reaching 15
            end else begin
                count <= count + 1; // Increment count
            end
        end
    end
 endmodule
