require('dotenv').config();
const { SongAttribute } = require('./models');

const actors = [
  "Vijay", "Ajith", "Rajinikanth", "Kamal Haasan", "Suriya", "Dhanush", "Vijay Sethupathi", 
  "Fahadh Faasil", "Karthi", "Sivakarthikeyan", "Vikram", "R. Parthiban", "Arya", "Jai", 
  "Atharvaa", "Gautham Karthik", "Jiiva", "Udhayanidhi Stalin", "Vishal", "Sundeep Kishan", 
  "Kalaiyarasan", "Harish Kalyan", "Ashok Selvan", "Arun Vijay", "Arulnithi", "Kathir", 
  "Santhosh Prathap", "Vimal", "M. Sasikumar", "Samuthirakani", "Sathyaraj", "Sarathkumar", 
  "K. Bhagaraj", "Mohan", "Rahman", "S. J. Suryah", "Prashanth", "Mammootty (Tamil films)", 
  "Nivin Pauly (Tamil)", "Dulquer Salmaan (Tamil)", "Vijay Antony", "Yogi Babu", "Soori", 
  "Senthil", "Goundamani", "Vadivelu", "Vivek", "Santhanam", "Sriman", "Anandraj"
];

const heroines = [
  "Nayanthara", "Trisha", "Jyothika", "Samantha", "Sai Pallavi", "Aishwarya Rai", "Shalini", 
  "Simran", "Asin", "Anushka Shetty", "Kajal Aggarwal", "Tamannaah", "Keerthy Suresh", 
  "Rashmika Mandanna", "Pooja Hegde", "Anjali", "Parvathy Thirvothu", "Aparna Balamurali", 
  "Manju Warrier", "Amala Paul", "Taapsee Pannu", "Rakul Preet Singh", "Meena", "Khushbu", 
  "Nagma", "Rambha", "Roja", "Devayani", "Heera Rajagopal", "Sneha", "Genelia D'Souza", 
  "Shriya Saran", "Lekha Washington", "Andrea Jeremiah", "Regina Cassandra", "Catherine Tresa", 
  "Raashi Khanna", "Nithya Menen", "Anupama Parameswaran", "Krithi Shetty", "Aishwarya Lekshmi", 
  "Dushara Vijayan", "Malavika Mohanan", "Aditi Rao Hydari", "Sanjana Singh", "Mia George", 
  "Megha Akash", "Ritika Singh", "Varalaxmi Sarathkumar", "Aishwariyaa Rajinikanth"
];

const singers = [
  "S. P. Balasubrahmanyam", "K. J. Yesudas", "Hariharan", "Unnikrishnan", "Shreya Ghoshal", 
  "Chithra", "Sujatha", "Anuradha Sriram", "Sadhana Sargam", "Shankar Mahadevan", "Udit Narayan", 
  "Alka Yagnik", "Nithyashree Mahadevan", "Bombay Jayashree", "Vani Jairam", "S. Janaki", 
  "P. Susheela", "K. S. Chithra", "Swarnalatha", "Mano", "S. N. Surendar", "P. Unnikrishnan", 
  "T. M. Soundararajan", "M. K. Thyagaraja Bhagavathar", "Mahathi", "Harini", "Karthik", 
  "Vijay Prakash", "Benny Dayal", "Sid Sriram", "Anirudh Ravichander", "Dhanush", "Sean Roldan", 
  "G. V. Prakash", "Yuvan Shankar Raja", "Hip Hop Thamizha", "Keba Jeremiah", "Saroja", 
  "Bhavatharini", "Chinmayi", "Madhumitha", "Sathya Prakash", "Deepak Blue", "Mukesh", 
  "Ranjith", "Vishnu Edavan", "Ravi", "Venkat", "Sundar Narayana Rao", "Vignesh Narayanan"
];

const movies = [
  "Endhiran", "Sivaji", "Baasha", "Nayagan", "Thalapathi", "Mankatha", "Master", "Vikram", 
  "Soorarai Pottru", "Thiruchitrambalam", "Super Deluxe", "Maamannan", "Vada Chennai", 
  "Asuran", "Viswasam", "Vedhalam", "Theri", "Sarkar", "Bigil", "Beast", "Jailer", "Leo", 
  "Ponniyin Selvan 1", "Ponniyin Selvan 2", "KGF (Tamil)", "RRR (Tamil)", "Pushpa (Tamil)", 
  "Kantara (Tamil)", "96", "Remo", "Naanum Rowdy Dhaan", "OK Kanmani", "I", "2.0", "Muthu", 
  "Ulagam Sutrum Valiban", "Irumbu Thirai", "Thani Oruvan", "Kaithi", "Kanchana", "Aranmanai", 
  "Chandramukhi", "Muni", "Pizza", "Maya", "Dhuruvangal Pathinaaru", "Ratsasan", "Imaikka Nodigal", 
  "Nerkonda Paarvai", "Maanaadu"
];

const directors = [
  "A. R. Rahman", "Ilaiyaraaja", "S. V. Venkatraman", "M. S. Viswanathan", "K. V. Mahadevan", 
  "Deva", "S. A. Rajkumar", "Harris Jayaraj", "Yuvan Shankar Raja", "Anirudh Ravichander", 
  "G. V. Prakash Kumar", "D. Imman", "Vijay Antony", "Santhosh Narayanan", "Sean Roldan", 
  "Shankar–Ehsaan–Loy (Tamil)", "S. Thaman", "Himesh Reshammiya (Tamil)", "Bappi Lahiri (Tamil)", 
  "R. D. Burman (Tamil)", "Vidyasagar", "Bharathwaj", "Sirpy", "Soundaryan", "Iniyavan", 
  "Ganesh Raghavendra", "Shruti Haasan", "Chinmayi (as MD)", "Gopi Sundar", "Rajesh Murugesan", 
  "Sathyan", "Sivam", "Adithya", "Sabesh–Murali", "Dharan", "James Vasanthan", "C. Sathya", 
  "Mithun Eshwar", "Arrol Corelli", "A. H. Kaashif", "Kaushik", "Vishal Chandrasekhar", 
  "Rahul Raj", "Ronnie Raphael", "Jose Franklin", "Richard Ramesh", "Maria Jenifer", 
  "Tony Britto", "Bijibal", "Ashwin Vinayagamoorthy"
];

const genres = [
  "Action", "Romance", "Comedy", "Drama", "Thriller", "Crime", "Sci-Fi", "Historical", 
  "Fantasy", "Supernatural", "Horror", "Mystery", "Political", "Sports", "Biopic", "Family", 
  "Musical", "War", "Western", "Spy", "Heist", "Parody", "Black Comedy", "Road Film", 
  "Coming-of-Age", "Survival", "Disaster", "Cyberpunk", "Steampunk", "Dystopian", "Utopian", 
  "Mythological", "Epic", "Period Drama", "Medieval", "Folkloric", "Experimental", "Art House", 
  "Romantic Comedy", "Action Comedy", "Action Thriller", "Crime Drama", "Psychological Thriller", 
  "Neo-Noir", "Superhero", "Zombie", "Vampire", "Time Travel", "Slasher", "Musical Drama"
];

async function run() {
  const records = [];

  actors.forEach(name => records.push({ type: 'Actor', name }));
  heroines.forEach(name => records.push({ type: 'Heroine', name }));
  singers.forEach(name => records.push({ type: 'Singer', name }));
  movies.forEach(name => records.push({ type: 'Movie', name }));
  directors.forEach(name => records.push({ type: 'MusicDirector', name }));
  genres.forEach(name => records.push({ type: 'Genre', name }));

  try {
    console.log(`Starting bulk insertion of ${records.length} attributes...`);
    const inserted = await SongAttribute.bulkCreate(records, { ignoreDuplicates: true });
    console.log(`Insertion completed! Successfully added/verified attributes.`);
    process.exit(0);
  } catch (error) {
    console.error('Insertion failed:', error);
    process.exit(1);
  }
}

run();
